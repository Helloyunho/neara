//
//  NearaConnection+Streams.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Network
import os

extension NearaConnection {
    // MARK: - Private Methods

    private func outboundStream(for data: Data) -> NWConnection? {
        dispatchPrecondition(condition: .onQueue(queue))

        if MessageLane.of(serialized: data) == .input { return inputStream }

        return controlStream
    }

    private func isActiveOutboundStream(_ stream: NWConnection) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))

        return controlStream === stream || inputStream === stream
    }

    /// Microphone audio is loss-tolerant and latency-critical, so it goes
    /// out as a QUIC datagram: an oversized or failed send drops one
    /// 10 ms frame instead of tearing down the transport.
    private func sendMicrophoneDatagram(_ data: Data, ticket: VideoSubmissionBudget.Ticket?) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard let datagramFlow else {
            ticket?.finish()
            return
        }

        let usableSize =
            (datagramFlow.metadata(definition: NWProtocolQUIC.definition)
                as? NWProtocolQUIC.Metadata)?.usableDatagramFrameSize ?? 0

        guard data.count <= usableSize else {
            ticket?.finish()
            droppedMicrophoneDatagrams += 1

            if droppedMicrophoneDatagrams % 100 == 1 {
                NearaLog.network.warning(
                    "Dropped oversized microphone datagram size=\(data.count, privacy: .public) usable=\(usableSize, privacy: .public) totalDropped=\(self.droppedMicrophoneDatagrams, privacy: .public)"
                )
            }
            return
        }

        datagramFlow.send(
            content: data, contentContext: .defaultMessage, isComplete: true,
            completion: .contentProcessed { error in
                ticket?.finish()

                if let error {
                    NearaLog.network.error(
                        "Microphone datagram send failed: \(String(describing: error), privacy: .public)"
                    )
                }
            })
    }

    private func enqueueSend(
        _ data: Data, on expectedConnectionID: UUID, sessionContext: SessionContext?,
        ticket: VideoSubmissionBudget.Ticket? = nil
    ) {
        queue.async { [weak self] in
            guard let self, let generation = self.activeGeneration,
                self.connectionID == expectedConnectionID,
                self.authenticatedConnectionID == expectedConnectionID,
                self.sessionFence.isCurrentTransport(generation)
            else {
                ticket?.finish()
                return
            }

            if MessageLane.of(serialized: data) == .microphone {
                // Microphone audio is only ever session data.
                guard let sessionContext,
                    self.sessionFence.performIfActive(
                        sessionContext, { self.sendMicrophoneDatagram(data, ticket: ticket) })
                else {
                    ticket?.finish()
                    return
                }

                return
            }

            guard let stream = self.outboundStream(for: data) else {
                ticket?.finish()
                let kind = sessionContext == nil ? "control message" : "session data"
                NearaLog.network.warning("Discarded \(kind, privacy: .public): stream unavailable")
                return
            }

            let performSend = {
                stream.send(
                    content: data,
                    completion: .contentProcessed {
                        [weak weakSelf = self, weak weakStream = stream] error in

                        ticket?.finish()

                        guard let self = weakSelf, let stream = weakStream, let error else {
                            return
                        }

                        self.enqueueSendFailure(
                            error, stream: stream, connectionID: expectedConnectionID,
                            generation: generation)
                    })
            }

            let submitted: Bool
            if let sessionContext {
                submitted = self.sessionFence.performIfActive(sessionContext, performSend)
            } else {
                submitted = self.sessionFence.performIfAuthenticated(
                    connectionID: expectedConnectionID, performSend)
            }

            if !submitted {
                ticket?.finish()
                let kind = sessionContext == nil ? "control message" : "session data"
                NearaLog.network.debug("Fence: discarded stale \(kind, privacy: .public)")
            }
        }
    }

    // MARK: - Methods

    func send(_ data: Data, on expectedConnectionID: UUID) {
        enqueueSend(data, on: expectedConnectionID, sessionContext: nil)
    }

    func sendSessionData(
        _ data: Data, context: SessionContext, ticket: VideoSubmissionBudget.Ticket? = nil
    ) { enqueueSend(data, on: context.connectionID, sessionContext: context, ticket: ticket) }

    /// Terminates the transport if a long-lived outbound stream
    /// (control or input) fails independently of the QUIC group.
    func installOutboundStreamFailureHandler(
        on stream: NWConnection, connectionID: UUID, generation: UUID
    ) {
        stream.stateUpdateHandler = { [weak self, weak stream] state in
            guard let self, let stream, self.isActiveOutboundStream(stream),
                self.connectionID == connectionID, self.sessionFence.isCurrentTransport(generation)
            else { return }

            if case .failed(let error) = state {
                self.closeCurrentTransport(
                    generation: generation, reason: .connectionFailed(String(describing: error)))
            }
        }
    }

    func receiveControl(
        from stream: NWConnection, connectionID: UUID, generation: UUID,
        configuration: NearaConnectionConfiguration
    ) {
        stream.receive(minimumIncompleteLength: 1, maximumLength: StreamMessage.receiveChunkSize) {
            [weak self, weak stream] data, _, isComplete, error in

            guard let self, let stream, self.controlStream === stream,
                self.connectionID == connectionID, self.authenticatedConnectionID == connectionID,
                self.sessionFence.isCurrentTransport(generation)
            else { return }

            do {
                if let data, !data.isEmpty {
                    let messages = try self.controlFramer.feed(data)

                    for message in messages {
                        guard self.sessionFence.isCurrentTransport(generation) else { return }

                        self.deliver(
                            .message(message, connectionID: connectionID), generation: generation,
                            using: configuration)
                    }
                }
            } catch let error as StreamFramerError {
                self.closeForFramerError(error, generation: generation)
                return
            } catch {
                self.closeCurrentTransport(
                    generation: generation, reason: .framingFailed(String(describing: error)))
                return
            }

            if let error {
                self.closeCurrentTransport(
                    generation: generation, reason: .receiveFailed(String(describing: error)))
                return
            }

            if isComplete {
                do {
                    try self.controlFramer.finish()
                    self.closeCurrentTransport(generation: generation, reason: .endOfStream)
                } catch {
                    self.closeCurrentTransport(
                        generation: generation, reason: .truncatedStream(String(describing: error)))
                }

                return
            }

            self.receiveControl(
                from: stream, connectionID: connectionID, generation: generation,
                configuration: configuration)
        }
    }

    func deliver(
        _ event: NearaConnectionEvent, generation: UUID,
        using configuration: NearaConnectionConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        let fence = sessionFence
        var ticket: VideoSubmissionBudget.Ticket?
        var deliveredEvent = event

        if case .message(let message, let connectionID) = event, message.type == .videoFrame {
            if let acquired = videoEventBudget.acquire() {
                ticket = acquired
                videoDropMarkerSent = false
            } else {
                // The main thread is behind (e.g. a hitch at 120 fps).
                // Drop the frame instead of the connection; the receiver
                // waits for a keyframe and asks the Mac for one.
                guard !videoDropMarkerSent else { return }

                videoDropMarkerSent = true
                NearaLog.network.warning("Main-thread video event budget full")
                deliveredEvent = .videoDropped(connectionID: connectionID)
            }
        }

        let eventTicket = ticket
        let finalEvent = deliveredEvent

        DispatchQueue.main.async {
            defer { eventTicket?.finish() }

            let isTerminal: Bool
            if case .terminated = finalEvent { isTerminal = true } else { isTerminal = false }

            guard
                TransportLifecyclePolicy.permitsEventDelivery(
                    isTerminal: isTerminal, generation: generation, fence: fence)
            else {
                NearaLog.network.debug("Discarded obsolete event")
                return
            }

            configuration.onEvent(finalEvent)
        }
    }

    func enqueueSendFailure(
        _ error: NWError, stream: NWConnection, connectionID: UUID, generation: UUID
    ) {
        let description = String(describing: error)

        queue.async { [weak self, weak stream] in
            guard let self, let stream, self.isActiveOutboundStream(stream) else { return }

            guard
                TransportLifecyclePolicy.ownsConnectionFailure(
                    generation: generation, activeGeneration: self.activeGeneration,
                    failedConnectionID: connectionID, activeConnectionID: self.connectionID,
                    fence: self.sessionFence)
            else { return }

            NearaLog.network.error("Send failed: \(description, privacy: .public)")

            self.closeCurrentTransport(generation: generation, reason: .sendFailed(description))
        }
    }
}
