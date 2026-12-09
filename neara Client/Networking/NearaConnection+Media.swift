//
//  NearaConnection+Media.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Network
import os

extension NearaConnection {
    // MARK: - Private Methods

    private func deliverVideoMessage(
        _ message: StreamMessage, fastPath: VideoFastPath?, connectionID: UUID, generation: UUID,
        configuration: NearaConnectionConfiguration
    ) {
        if let fastPath,
            let authorized = try? SessionMessageGate.unwrapIncoming(
                message, localRole: .client, connectionID: connectionID,
                authorizedConnectionID: connectionID, grant: fastPath.grant),
            fastPath.onVideoMessage(authorized)
        {
            if authorized.type == .videoFrame {
                fastPath.onFrameStats(authorized.payload.count, authorized.timestamp)
            }
            return
        }

        deliver(
            .message(message, connectionID: connectionID), generation: generation,
            using: configuration)
    }

    // MARK: - Types

    /// Accumulates messages from a single incoming Mac -> iPad video
    /// stream until FIN so each stream yields `[videoConfiguration]? + videoFrame`.
    final class IncomingVideoStream {
        let stream: NWConnection
        let framer = StreamFramer()
        private(set) var configuration: StreamMessage?
        private(set) var frame: StreamMessage?

        init(stream: NWConnection) { self.stream = stream }

        func append(_ messages: [StreamMessage]) -> Bool {
            for message in messages {
                switch message.type {
                case .videoConfiguration:
                    guard configuration == nil, frame == nil else { return false }

                    configuration = message

                case .videoFrame:
                    guard frame == nil else { return false }

                    frame = message

                default: return false
                }
            }

            return true
        }

        func finish() throws -> VideoFrameUnit? {
            try framer.finish()

            guard let frame else { return nil }

            return VideoFrameUnit(configuration: configuration, frame: frame)
        }
    }

    // MARK: - Methods

    static func dispatchInterval(for duration: Duration) -> DispatchTimeInterval {
        guard duration > .zero else { return .nanoseconds(0) }

        let components = duration.components
        // Round up sub-nanosecond fractions so the timer does not fire
        // slightly before `ContinuousClock.now` reaches `deadline`.
        let extraNanosecond: Int64 = components.attoseconds % 1_000_000_000 == 0 ? 0 : 1
        let subsecondNanoseconds = components.attoseconds / 1_000_000_000 + extraNanosecond

        let (secondsNanos, overflow1) = components.seconds.multipliedReportingOverflow(
            by: 1_000_000_000)
        let (totalNanos, overflow2) = secondsNanos.addingReportingOverflow(subsecondNanoseconds)

        if overflow1 || overflow2 || totalNanos > Int64(Int.max) { return .nanoseconds(Int.max) }

        return .nanoseconds(Int(totalNanos))
    }

    static func parseAudioDatagram(_ data: Data) -> StreamMessage? {
        guard let message = try? StreamFramer.decodeSingle(data), message.type == .audioFrame else {
            return nil
        }

        return message
    }

    /// The next session's sender counts frames from zero again, so
    /// nothing buffered from the ended one may carry over.
    func resetVideoOrderAfterSession() {
        queue.async { [weak self] in
            guard let self else { return }

            self.videoReorderBuffer.reset()
            self.scheduledReorderDeadline = nil
            self.videoDropMarkerSent = false
            self.activeVideoFastPath = nil
        }
    }

    func acceptVideoStream(
        _ stream: NWConnection, connectionID: UUID, generation: UUID,
        configuration: NearaConnectionConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        activeVideoStreams[ObjectIdentifier(stream)] = stream
        stream.start(queue: queue)

        let incoming = IncomingVideoStream(stream: stream)
        receiveVideo(
            from: incoming, connectionID: connectionID, generation: generation,
            configuration: configuration)
    }

    func receiveVideo(
        from incoming: IncomingVideoStream, connectionID: UUID, generation: UUID,
        configuration: NearaConnectionConfiguration
    ) {
        let stream = incoming.stream

        stream.receive(minimumIncompleteLength: 1, maximumLength: 1024 * 1024) {
            [weak self, weak stream] data, _, isComplete, error in

            guard let self, let stream,
                self.activeVideoStreams[ObjectIdentifier(stream)] === stream,
                self.connectionID == connectionID, self.authenticatedConnectionID == connectionID,
                self.sessionFence.isCurrentTransport(generation)
            else { return }

            do {
                if let data, !data.isEmpty {
                    let messages = try incoming.framer.feed(data)

                    guard incoming.append(messages) else {
                        self.finishVideoStream(stream)
                        self.closeCurrentTransport(
                            generation: generation,
                            reason: .framingFailed("Unexpected message sequence on video stream"))
                        return
                    }
                }
            } catch let error as StreamFramerError {
                self.finishVideoStream(stream)
                self.closeForFramerError(error, generation: generation)
                return
            } catch {
                self.finishVideoStream(stream)
                self.closeCurrentTransport(
                    generation: generation, reason: .framingFailed(String(describing: error)))
                return
            }

            if error != nil {
                // The Mac may cancel an in-flight frame stream during
                // keyframe recovery; drop only this stream so the
                // reorder buffer skips it without killing the session.
                self.finishVideoStream(stream)
                return
            }

            if isComplete {
                self.finishVideoStream(stream)

                do {
                    guard let unit = try incoming.finish() else {
                        // A cancelled in-flight frame stream can finish
                        // empty (or with only config) before the frame arrives.
                        return
                    }

                    let output = self.videoReorderBuffer.insert(unit, now: ContinuousClock().now)

                    self.handleVideoReorderOutput(
                        output, connectionID: connectionID, generation: generation,
                        configuration: configuration)
                } catch StreamFramerError.truncatedMessage {
                    // Cancelled mid-frame by keyframe recovery; drop only
                    // this stream so the reorder buffer skips it.
                    return
                } catch {
                    self.closeCurrentTransport(
                        generation: generation, reason: .framingFailed(String(describing: error)))
                }

                return
            }

            self.receiveVideo(
                from: incoming, connectionID: connectionID, generation: generation,
                configuration: configuration)
        }
    }

    func finishVideoStream(_ stream: NWConnection) {
        dispatchPrecondition(condition: .onQueue(queue))

        let removed = activeVideoStreams.removeValue(forKey: ObjectIdentifier(stream))
        stream.stateUpdateHandler = nil
        stream.cancel()

        guard removed != nil else { return }

        completedVideoStreams += 1

        let window = TLSConfiguration.sessionInitialMaxUnidirectionalStreams
        guard advertisedMaxVideoStreams - completedVideoStreams <= window / 2,
            let quicMetadata = group?.metadata(definition: NWProtocolQUIC.definition)
                as? NWProtocolQUIC.Metadata
        else { return }

        let newLimit = completedVideoStreams + window
        quicMetadata.localMaxStreamsUnidirectional = newLimit
        advertisedMaxVideoStreams = newLimit
    }

    func handleVideoReorderOutput(
        _ output: VideoReorderOutput, connectionID: UUID, generation: UUID,
        configuration: NearaConnectionConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        let fastPath: VideoFastPath?
        if let active = activeVideoFastPath,
            active.context.connectionID == connectionID,
            sessionFence.isActive(active.context)
        {
            fastPath = active
        } else {
            fastPath = nil
        }

        for unit in output.deliver {
            guard sessionFence.isCurrentTransport(generation) else { return }

            if let videoConfiguration = unit.configuration {
                deliverVideoMessage(
                    videoConfiguration, fastPath: fastPath, connectionID: connectionID,
                    generation: generation, configuration: configuration)
            }

            guard sessionFence.isCurrentTransport(generation) else { return }

            deliverVideoMessage(
                unit.frame, fastPath: fastPath, connectionID: connectionID,
                generation: generation, configuration: configuration)
        }

        if output.gaveUp {
            guard sessionFence.isCurrentTransport(generation) else { return }

            NearaLog.network.warning("Reorder buffer gave up on missing frame")
            if let fastPath {
                fastPath.onVideoDropped()
            } else {
                deliver(
                    .videoDropped(connectionID: connectionID), generation: generation,
                    using: configuration)
            }
        }

        scheduleVideoReorderExpirationIfNeeded(
            connectionID: connectionID, generation: generation, configuration: configuration)
    }

    /// Schedules a single expiration timer for the current reorder
    /// deadline so missing video frames are skipped promptly.
    func scheduleVideoReorderExpirationIfNeeded(
        connectionID: UUID, generation: UUID, configuration: NearaConnectionConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard let deadline = videoReorderBuffer.nextDeadline else {
            scheduledReorderDeadline = nil
            return
        }

        guard scheduledReorderDeadline != deadline else { return }

        scheduledReorderDeadline = deadline

        let remaining = ContinuousClock().now.duration(to: deadline)
        let delay = Self.dispatchInterval(for: remaining)

        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.connectionID == connectionID,
                self.authenticatedConnectionID == connectionID,
                self.sessionFence.isCurrentTransport(generation)
            else { return }

            if self.scheduledReorderDeadline == deadline { self.scheduledReorderDeadline = nil }

            let output = self.videoReorderBuffer.expire(now: ContinuousClock().now)

            self.handleVideoReorderOutput(
                output, connectionID: connectionID, generation: generation,
                configuration: configuration)
        }
    }

    func receiveAudioDatagram(
        from datagramFlow: NWConnection, connectionID: UUID, generation: UUID,
        configuration: NearaConnectionConfiguration
    ) {
        datagramFlow.receiveMessage { [weak self, weak datagramFlow] data, _, _, error in
            guard let self, let datagramFlow, self.datagramFlow === datagramFlow,
                self.connectionID == connectionID, self.authenticatedConnectionID == connectionID,
                self.sessionFence.isCurrentTransport(generation)
            else { return }

            if let data, !data.isEmpty, let message = Self.parseAudioDatagram(data) {
                self.deliver(
                    .message(message, connectionID: connectionID), generation: generation,
                    using: configuration)
            }

            if error != nil { return }

            self.receiveAudioDatagram(
                from: datagramFlow, connectionID: connectionID, generation: generation,
                configuration: configuration)
        }
    }
}
