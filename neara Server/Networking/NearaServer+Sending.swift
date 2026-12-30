//
//  NearaServer+Sending.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Network
import os

extension NearaServer {
    nonisolated func sendSessionData(
        _ data: Data, context: SessionContext, ticket: VideoSubmissionBudget.Ticket? = nil
    ) {
        queue.async { [weak self] in
            guard let self, let serverGeneration = self.activeGeneration,
                self.serverFence.isCurrentTransport(serverGeneration),
                let peer = self.peers[context.connectionID], peer.isAuthenticated,
                peer.sessionFence.isCurrentTransport(peer.generation)
            else {
                ticket?.finish()
                return
            }

            let submitted = peer.sessionFence.performIfActive(context) {
                self.dispatchOutgoingData(data, to: peer, sessionContext: context, ticket: ticket)
            }

            if !submitted {
                ticket?.finish()

                NearaLog.network.debug("Fence: discarded stale session data")
            }
        }
    }

    func send(_ data: Data, on expectedConnectionID: UUID) {
        queue.async { [weak self] in
            guard let self, let serverGeneration = self.activeGeneration,
                self.serverFence.isCurrentTransport(serverGeneration),
                let peer = self.peers[expectedConnectionID], peer.isAuthenticated,
                peer.sessionFence.isCurrentTransport(peer.generation)
            else { return }

            let submitted = peer.sessionFence.performIfAuthenticated(
                connectionID: expectedConnectionID
            ) { self.dispatchOutgoingData(data, to: peer, sessionContext: nil, ticket: nil) }

            if !submitted { NearaLog.network.debug("Fence: discarded stale control message") }
        }
    }

    func dispatchOutgoingData(
        _ data: Data, to peer: HostPeerTransport, sessionContext: SessionContext?,
        ticket: VideoSubmissionBudget.Ticket?
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard let lane = MessageLane.of(serialized: data) else {
            ticket?.finish()
            return
        }

        switch lane {
        case .control:
            sendControlMessage(data, to: peer, sessionContext: sessionContext, ticket: ticket)

        case .video:
            sendVideoMessage(data, to: peer, sessionContext: sessionContext, ticket: ticket)

        case .audio: sendAudioDatagram(data, to: peer, ticket: ticket)

        case .input, .microphone:
            // Input and microphone audio only flow from client to host.
            ticket?.finish()
        }
    }

    /// Sends on the client's control stream, or queues until the stream arrives
    /// (QUIC streams only appear at the peer once data is sent on them).
    func sendControlMessage(
        _ data: Data, to peer: HostPeerTransport, sessionContext: SessionContext?,
        ticket: VideoSubmissionBudget.Ticket?
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        if let controlStream = peer.controlStream {
            submitControlMessage(data, on: controlStream, peer: peer, ticket: ticket)
            return
        }

        guard peer.pendingControlMessages.count < HostPeerTransport.maximumPendingControlMessages
        else {
            ticket?.finish()
            NearaLog.network.warning(
                "Dropped pending control message: queue full (\(HostPeerTransport.maximumPendingControlMessages, privacy: .public))"
            )
            return
        }

        peer.pendingControlMessages.append(
            HostPeerTransport.PendingControlMessage(
                data: data, sessionContext: sessionContext, ticket: ticket))
    }

    func flushPendingControlMessages(on controlStream: NWConnection, for peer: HostPeerTransport) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard !peer.pendingControlMessages.isEmpty else { return }

        let queued = peer.pendingControlMessages
        peer.pendingControlMessages.removeAll()

        for item in queued {
            if let context = item.sessionContext {
                let submitted = peer.sessionFence.performIfActive(context) {
                    self.submitControlMessage(
                        item.data, on: controlStream, peer: peer, ticket: item.ticket)
                }

                if !submitted {
                    item.ticket?.finish()
                    NearaLog.network.debug("Fence: discarded stale session data")
                }
            } else {
                let submitted = peer.sessionFence.performIfAuthenticated(
                    connectionID: peer.connectionID
                ) {
                    self.submitControlMessage(
                        item.data, on: controlStream, peer: peer, ticket: item.ticket)
                }

                if !submitted {
                    item.ticket?.finish()
                    NearaLog.network.debug("Fence: discarded stale control message")
                }
            }
        }
    }

    func submitControlMessage(
        _ data: Data, on controlStream: NWConnection, peer: HostPeerTransport,
        ticket: VideoSubmissionBudget.Ticket?
    ) {
        let group = peer.group
        let connectionID = peer.connectionID
        let peerGeneration = peer.generation

        controlStream.send(
            content: data,
            completion: .contentProcessed { [weak self, weak group] error in

                ticket?.finish()

                guard let self, let group, let error else { return }

                self.enqueueSendFailure(
                    error, group: group, connectionID: connectionID, peerGeneration: peerGeneration)
            })
    }

    /// Holds `videoConfiguration` until the next `videoFrame` so both arrive
    /// together in order on one unidirectional per-frame stream.
    func sendVideoMessage(
        _ data: Data, to peer: HostPeerTransport, sessionContext: SessionContext?,
        ticket: VideoSubmissionBudget.Ticket?
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard let type = StreamMessage.messageType(ofSerialized: data) else {
            ticket?.finish()
            return
        }

        switch type {
        case .videoConfiguration:
            peer.storePendingVideoConfiguration(
                data: data, sessionContext: sessionContext, ticket: ticket)

        case .videoFrame:
            let pendingConfig = peer.takePendingVideoConfiguration(matching: sessionContext)

            let payload: Data
            let configTicket: VideoSubmissionBudget.Ticket?

            if let pendingConfig {
                var combined = Data(capacity: pendingConfig.data.count + data.count)
                combined.append(pendingConfig.data)
                combined.append(data)
                payload = combined
                configTicket = pendingConfig.ticket
            } else {
                payload = data
                configTicket = nil
            }

            guard
                let stream = peer.group.extract(
                    connectionTo: nil,
                    using: TLSConfiguration.sessionQUICOptions(unidirectional: true))
            else {
                configTicket?.finish()
                ticket?.finish()
                return
            }

            let streamID = ObjectIdentifier(stream)
            let group = peer.group
            let connectionID = peer.connectionID
            let peerGeneration = peer.generation

            peer.openVideoStreams[streamID] = HostPeerTransport.OpenVideoStream(
                connection: stream, configTicket: configTicket, frameTicket: ticket)

            stream.start(queue: queue)

            stream.send(
                content: payload, contentContext: .finalMessage, isComplete: true,
                completion: .contentProcessed { [weak self, weak group, weak stream] error in

                    configTicket?.finish()
                    ticket?.finish()

                    guard let self, let group, let stream else { return }

                    let removed: HostPeerTransport.OpenVideoStream?
                    if let current = self.peers[connectionID], current.group === group {
                        removed = current.openVideoStreams.removeValue(forKey: streamID)
                    } else {
                        removed = nil
                    }

                    // Streams cancelled intentionally (e.g. on requestKeyframe
                    // or peer close) are already removed from openVideoStreams.
                    guard removed != nil else { return }

                    guard let error else {
                        // "Processed" means handed to QUIC, not delivered.
                        // Close a little later so the frame's last bytes
                        // and the stream's end still go out.
                        self.queue.asyncAfter(deadline: .now() + Self.videoStreamLinger) {
                            stream.stateUpdateHandler = nil
                            stream.cancel()
                        }
                        return
                    }

                    stream.stateUpdateHandler = nil
                    stream.cancel()

                    self.enqueueSendFailure(
                        error, group: group, connectionID: connectionID,
                        peerGeneration: peerGeneration)
                })

        default: ticket?.finish()
        }
    }

    func usableDatagramFrameSize(for peer: HostPeerTransport, datagramFlow: NWConnection) -> Int {
        if let flowMetadata = datagramFlow.metadata(definition: NWProtocolQUIC.definition)
            as? NWProtocolQUIC.Metadata, flowMetadata.usableDatagramFrameSize > 0
        {
            return flowMetadata.usableDatagramFrameSize
        }

        if let groupMetadata = peer.group.metadata(definition: NWProtocolQUIC.definition)
            as? NWProtocolQUIC.Metadata
        {
            return groupMetadata.usableDatagramFrameSize
        }

        return 0
    }

    func sendAudioDatagram(
        _ data: Data, to peer: HostPeerTransport, ticket: VideoSubmissionBudget.Ticket?
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard let datagramFlow = peer.datagramFlow else {
            ticket?.finish()
            return
        }

        let usableSize = usableDatagramFrameSize(for: peer, datagramFlow: datagramFlow)

        guard data.count <= usableSize else {
            ticket?.finish()
            peer.droppedAudioDatagrams += 1

            if peer.droppedAudioDatagrams % 100 == 1 {
                NearaLog.network.warning(
                    "Dropped oversized audio datagram size=\(data.count, privacy: .public) usable=\(usableSize, privacy: .public) totalDropped=\(peer.droppedAudioDatagrams, privacy: .public)"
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
                        "Audio datagram send failed: \(String(describing: error), privacy: .public)"
                    )
                }
            }
        )
    }
}
