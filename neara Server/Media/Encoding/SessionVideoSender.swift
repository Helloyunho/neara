//
//  SessionVideoSender.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation
import os

nonisolated final class SessionVideoSender: @unchecked Sendable {
    // MARK: - Private Types

    private enum State: Equatable {
        case awaitingKeyframe
        case streaming
        case recovering
        case closed
    }

    /// How the stream gets a decodable frame back after a loss.
    private enum RecoveryKind: Equatable {
        /// A whole new keyframe: always works, but large.
        case keyframe
        /// A predicted frame referencing only frames the iPad confirmed:
        /// a fraction of the size.
        case longTermRefresh
    }

    /// Escalate to a keyframe when another recovery is needed this soon
    /// after a refresh: the refresh probably did not work.
    private static let refreshRetryWindow: Duration = .seconds(1)

    /// How many sent frames' reference tokens to remember while
    /// waiting for the iPad to acknowledge them.
    private static let maximumTrackedReferences = 512

    /// Serial-number order that survives wrapping past `UInt32.max`.
    private static func isBefore(_ a: UInt32, _ b: UInt32) -> Bool { Int32(bitPattern: b &- a) > 0 }

    // MARK: - Private Properties

    private let scope: SessionWorkScope
    private let grant: SessionGrant

    private let sendSessionData: (Data, SessionContext, VideoSubmissionBudget.Ticket?) -> Void

    private let budget = VideoSubmissionBudget(limit: 4)

    /// Guards the mutable state below. Private methods named `...Locked` expect
    /// it held.
    private let lock = NSLock()
    private let onFailure: (String) -> Void

    private var state: State = .awaitingKeyframe
    private var recoveryKind: RecoveryKind = .keyframe
    private var lastRefreshStartedAt: ContinuousClock.Instant?

    private var supportsLongTermReferences = false
    /// Sent frames that can become long-term references, oldest first.
    private var unacknowledgedReferences: [(sequence: UInt32, token: Int)] = []
    /// Tokens the iPad acknowledged, waiting to reach the encoder.
    private var pendingAcknowledgedTokens: [Int] = []
    /// The encoder holds at least one acknowledged reference in the current chain.
    private var hasAcknowledgedReference = false

    /// Smallest queuing delay the iPad reported this bitrate tick: a
    /// queue that persists through every report is real congestion.
    private var windowQueuingDelayMicros: UInt64?

    private var cachedConfiguration: StreamMessage?
    /// Frames not sent, for any reason.
    private var skippedFrames: UInt64 = 0
    /// Frames not sent because the link could not keep up. Drives the
    /// bitrate controller.
    private var congestionDrops: UInt64 = 0
    private var windowSentFrames: UInt64 = 0
    private var windowSentBytes: UInt64 = 0
    private var recoveryCount: UInt64 = 0
    private var nextSequenceNumber: UInt32 = 0
    private var statsTask: Task<Void, Never>?

    private var bitrateTask: Task<Void, Never>?
    private var bitrateController: AdaptiveBitrateController?
    private var initialBitRate: Int

    private var lastCongestionDropCount: UInt64 = 0
    private var bitrateHandler: ((Int) -> Void)?

    // MARK: - Private Methods

    private static func resolveBitratePolicy(
        controller: AdaptiveBitrateController?, fixedBitRate: Int?
    ) -> (controller: AdaptiveBitrateController?, targetBitRate: Int) {
        if let fixedBitRate {
            let target = max(AdaptiveBitrateController.minimumBitRate, fixedBitRate)
            NearaLog.video.info("Fixed bitrate target: \(target / 1000, privacy: .public) kbps")
            return (nil, target)
        }

        let resolved = controller ?? AdaptiveBitrateController()
        NearaLog.video.info(
            "Adaptive bitrate ceiling: \(resolved.maximumBitRate / 1000, privacy: .public) kbps")
        return (resolved, resolved.targetBitRate)
    }

    /// Counts a frame that was not sent. `congestion` marks the ones the
    /// bitrate controller should back off for.
    private func skipFrameLocked(congestion: Bool = false) {
        skippedFrames &+= 1
        if congestion { congestionDrops &+= 1 }
    }

    private func handleFrameLocked(_ message: StreamMessage, token: Int?) {
        switch state {
        case .closed: return

        case .awaitingKeyframe, .recovering:
            let isKeyframe = message.flags.contains(.keyframe)
            let isRecoveryPoint =
                !isKeyframe && state == .recovering && recoveryKind == .longTermRefresh
                && message.flags.contains(.recoveryPoint)

            guard isKeyframe || isRecoveryPoint else { return skipFrameLocked() }

            // Drain the old reference chain before
            // submitting a new decoding boundary.
            guard budget.outstandingCount == 0 else { return skipFrameLocked(congestion: true) }

            let wasRecovering = state == .recovering

            if isKeyframe {
                guard let configuration = cachedConfiguration else { return skipFrameLocked() }

                // Take both tickets first so the configuration never
                // goes out without its keyframe.
                guard let configTicket = budget.acquire() else {
                    return skipFrameLocked(congestion: true)
                }

                guard let frameTicket = budget.acquire() else {
                    configTicket.finish()
                    return skipFrameLocked(congestion: true)
                }

                guard submitLocked(configuration, ticket: configTicket) != nil else {
                    frameTicket.finish()
                    return
                }

                // A keyframe ends every earlier reference.
                unacknowledgedReferences.removeAll()
                pendingAcknowledgedTokens.removeAll()
                hasAcknowledgedReference = false

                guard sendFrameLocked(message, token: token, ticket: frameTicket) else { return }
            } else {
                // The decoder configuration is unchanged; resending it
                // would make the iPad wait for a keyframe.
                guard let frameTicket = budget.acquire() else {
                    return skipFrameLocked(congestion: true)
                }

                guard sendFrameLocked(message, token: token, ticket: frameTicket) else { return }
            }

            state = .streaming

            if wasRecovering {
                recoveryCount &+= 1

                NearaLog.video.info(
                    "Recovered with \(isKeyframe ? "keyframe" : "long-term refresh", privacy: .public): recoveries=\(self.recoveryCount, privacy: .public) skipped=\(self.skippedFrames, privacy: .public)"
                )
            } else {
                NearaLog.video.info("Streaming started")
            }

        case .streaming:
            guard let ticket = budget.acquire() else {
                beginRecoveryLocked()
                skipFrameLocked(congestion: true)

                NearaLog.video.warning("Congestion detected; recovering")
                return
            }

            sendFrameLocked(message, token: token, ticket: ticket)
        }
    }

    /// Sends a video frame and remembers it as a possible long-term
    /// reference. False when the send failed.
    @discardableResult private func sendFrameLocked(
        _ message: StreamMessage, token: Int?, ticket: VideoSubmissionBudget.Ticket
    ) -> Bool {
        guard let sequence = submitLocked(message, ticket: ticket) else { return false }

        rememberReferenceLocked(sequence: sequence, token: token)
        return true
    }

    /// Picks the cheapest recovery that should work.
    private func beginRecoveryLocked() {
        state = .recovering

        let now = ContinuousClock.now
        let refreshedRecently =
            lastRefreshStartedAt.map { now < $0.advanced(by: Self.refreshRetryWindow) } ?? false

        if supportsLongTermReferences, hasAcknowledgedReference, !refreshedRecently {
            recoveryKind = .longTermRefresh
            lastRefreshStartedAt = now
        } else {
            recoveryKind = .keyframe
        }
    }

    private func rememberReferenceLocked(sequence: UInt32, token: Int?) {
        guard supportsLongTermReferences, let token else { return }

        unacknowledgedReferences.append((sequence, token))

        let excess = unacknowledgedReferences.count - Self.maximumTrackedReferences
        if excess > 0 { unacknowledgedReferences.removeFirst(excess) }
    }

    /// Every frame from `first` through `last` decoded.
    private func acknowledgeDecodedLocked(from first: UInt32, through last: UInt32) {
        var index = 0

        while index < unacknowledgedReferences.count {
            let sequence = unacknowledgedReferences[index].sequence

            // Older than the iPad's chain: it never decoded these.
            if Self.isBefore(sequence, first) {
                index += 1
                continue
            }

            guard !Self.isBefore(last, sequence) else { break }

            pendingAcknowledgedTokens.append(unacknowledgedReferences[index].token)
            hasAcknowledgedReference = true
            index += 1
        }

        unacknowledgedReferences.removeFirst(index)
    }

    /// Sends `message` under the next sequence number and returns that
    /// number, or nil when the send failed.
    @discardableResult private func submitLocked(
        _ message: StreamMessage, ticket: VideoSubmissionBudget.Ticket
    ) -> UInt32? {
        let sequence = nextSequenceNumber
        let outgoing = StreamMessage(
            type: message.type, flags: message.flags, sequenceNumber: sequence,
            timestamp: message.timestamp, payload: message.payload)

        nextSequenceNumber &+= 1

        do {
            let authorized = try SessionMessageGate.wrapOutgoing(
                outgoing, localRole: .host, connectionID: scope.context.connectionID,
                authorizedConnectionID: scope.context.connectionID, grant: grant)

            sendSessionData(authorized.serialize(), scope.context, ticket)

            if message.type == .videoFrame { windowSentFrames &+= 1 }

            windowSentBytes &+= UInt64(message.payload.count)

            return sequence

        } catch {
            ticket.finish()

            failLocked("Video authorization failed: \(error)")

            return nil
        }
    }

    /// Open and still wanted by the session. Callers hold the lock.
    private var isLiveLocked: Bool { state != .closed && scope.isActive }

    private var pendingFailureReason: String?

    private func failLocked(_ reason: String) {
        guard state != .closed else { return }

        tearDownLocked()
        pendingFailureReason = reason
    }

    private func tearDownLocked() {
        state = .closed
        budget.close()
        cachedConfiguration = nil
        unacknowledgedReferences.removeAll()
        pendingAcknowledgedTokens.removeAll()
        statsTask?.cancel()
        statsTask = nil
        bitrateTask?.cancel()
        bitrateTask = nil
        bitrateHandler = nil
    }

    private func startBitrateControl() {
        let clock = ContinuousClock()

        bitrateTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: AdaptiveBitrateController.tickInterval) } catch {
                    return
                }

                guard let self, self.bitrateTick() else { return }
            }
        }
    }

    /// One AIMD step. Returns false once the sender closed
    /// or switches away from adaptive bitrate control.
    private func bitrateTick() -> Bool {
        lock.lock()

        guard isLiveLocked, bitrateController != nil else {
            lock.unlock()
            return false
        }

        let total = congestionDrops
        let dropped = total &- lastCongestionDropCount
        lastCongestionDropCount = total

        let delay = windowQueuingDelayMicros
        windowQueuingDelayMicros = nil

        let newTarget = bitrateController?.tick(
            .init(droppedFrames: dropped, queuingDelayMicros: delay))
        let handler = bitrateHandler

        lock.unlock()

        if let newTarget {
            NearaLog.video.debug(
                "Bitrate target: \(newTarget / 1000, privacy: .public) kbps (drops \(dropped, privacy: .public), delay \((delay ?? 0) / 1000, privacy: .public) ms)"
            )

            handler?(newTarget)
        }

        return true
    }

    private func startStatsLogging() {
        let clock = ContinuousClock()

        statsTask = Task { [weak self] in
            var lastTick = clock.now

            while !Task.isCancelled {
                do { try await clock.sleep(for: .seconds(5)) } catch { return }

                guard let self else { return }

                let now = clock.now
                let elapsed = lastTick.duration(to: now)
                lastTick = now

                guard self.logStatsSummary(elapsed: elapsed) else { return }
            }
        }
    }

    private func logStatsSummary(elapsed: Duration) -> Bool {
        lock.lock()
        let isClosed = !isLiveLocked
        let frames = windowSentFrames
        let bytes = windowSentBytes
        let dropped = congestionDrops
        windowSentFrames = 0
        windowSentBytes = 0
        lock.unlock()

        guard !isClosed else { return false }

        let components = elapsed.components
        let seconds = Double(components.seconds) + Double(components.attoseconds) / 1e18

        guard seconds > 0 else { return true }

        let fps = Double(frames) / seconds
        let sentKbps = (Double(bytes) * 8.0) / (seconds * 1000.0)

        NearaLog.video.debug(
            "Stats: host fps=\(fps, format: .fixed(precision: 1), privacy: .public) sentKbps=\(sentKbps, format: .fixed(precision: 0), privacy: .public) congestionDrops=\(dropped, privacy: .public)"
        )

        return true
    }

    // MARK: - Initialization

    init(
        scope: SessionWorkScope, grant: SessionGrant,
        bitrateController: AdaptiveBitrateController? = AdaptiveBitrateController(),
        fixedBitRate: Int? = nil,
        sendSessionData: @escaping (Data, SessionContext, VideoSubmissionBudget.Ticket?) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        self.scope = scope
        self.grant = grant
        self.sendSessionData = sendSessionData
        self.onFailure = onFailure

        let policy = Self.resolveBitratePolicy(
            controller: bitrateController, fixedBitRate: fixedBitRate)
        self.bitrateController = policy.controller
        self.initialBitRate = policy.targetBitRate

        startStatsLogging()

        if self.bitrateController != nil { startBitrateControl() }
    }

    convenience init(
        scope: SessionWorkScope, grant: SessionGrant, server: NearaServer,
        onFailure: @escaping (String) -> Void
    ) {
        self.init(
            scope: scope, grant: grant,
            sendSessionData: { data, context, ticket in
                server.sendSessionData(data, context: context, ticket: ticket)
            }, onFailure: onFailure)
    }

    // MARK: - Methods

    /// Receives new encoder targets from the bitrate policy.
    /// Invoked immediately with the initial target (once for
    /// fixed bitrate, or starting rate for AIMD).
    func setBitrateHandler(_ handler: @escaping (Int) -> Void) {
        lock.lock()
        bitrateHandler = handler
        let shouldApply = isLiveLocked
        let target = bitrateController?.targetBitRate ?? initialBitRate
        lock.unlock()

        if shouldApply { handler(target) }
    }

    func updateBitratePolicy(controller: AdaptiveBitrateController?, fixedBitRate: Int?) {
        lock.lock()

        guard isLiveLocked else {
            lock.unlock()
            return
        }

        bitrateTask?.cancel()
        bitrateTask = nil
        lastCongestionDropCount = congestionDrops

        let policy = Self.resolveBitratePolicy(controller: controller, fixedBitRate: fixedBitRate)
        bitrateController = policy.controller
        initialBitRate = policy.targetBitRate
        if policy.controller != nil { startBitrateControl() }

        let target = initialBitRate
        let handler = bitrateHandler
        lock.unlock()

        handler?(target)
    }

    func setSupportsLongTermReferences(_ supported: Bool) {
        lock.withLock { supportsLongTermReferences = supported }
    }

    /// Takes the iPad's report: delay feeds the bitrate controller, and
    /// decoded frames become references recovery may use.
    func receiveFeedback(_ feedback: VideoFeedback) {
        lock.withLock {
            guard isLiveLocked else { return }

            windowQueuingDelayMicros = min(
                windowQueuingDelayMicros ?? .max, UInt64(feedback.queuingDelayMicros))

            if feedback.hasDecodedChain {
                acknowledgeDecodedLocked(
                    from: feedback.chainStartSequence, through: feedback.lastDecodedSequence)
            }
        }
    }

    func send(_ message: StreamMessage, longTermReferenceToken: Int? = nil) {
        let failureReason: String? = lock.withLock {
            guard isLiveLocked else { return nil }

            switch message.type {
            case .videoConfiguration:
                let changed = cachedConfiguration?.payload != message.payload

                cachedConfiguration = message

                if changed && state == .streaming {
                    state = .recovering
                    recoveryKind = .keyframe
                }

            case .videoFrame: handleFrameLocked(message, token: longTermReferenceToken)

            default: failLocked("Invalid video message type")
            }

            let reason = pendingFailureReason
            pendingFailureReason = nil
            return reason
        }

        if let failureReason { onFailure(failureReason) }
    }

    func close() {
        lock.withLock { tearDownLocked() }
    }

    func shouldEncodeFrame() -> Bool {
        lock.withLock {
            guard isLiveLocked else { return false }

            // Streaming may keep a few frames in flight; a (re)start waits for a drained queue.
            let limit = state == .streaming ? budget.limit : 1

            if budget.outstandingCount < limit { return true }

            congestionDrops &+= 1
            return false
        }
    }

    /// What the encoder should do with the next frame: hand over new
    /// acknowledgements, and start recovery once the old chain drained.
    func nextEncodeRequest() -> VideoEncodeRequest {
        lock.withLock {
            var request = VideoEncodeRequest()
            request.acknowledgedTokens = pendingAcknowledgedTokens
            pendingAcknowledgedTokens.removeAll()

            guard scope.isActive, budget.outstandingCount == 0 else { return request }

            switch state {
            case .awaitingKeyframe: request.forceKeyframe = true

            case .recovering:
                if recoveryKind == .longTermRefresh {
                    request.forceLongTermRefresh = true
                } else {
                    request.forceKeyframe = true
                }

            case .streaming, .closed: break
            }

            return request
        }
    }

    func requestRecovery() {
        lock.withLock {
            guard state == .streaming, scope.isActive else { return }

            beginRecoveryLocked()
            congestionDrops &+= 1

            NearaLog.video.info("Client requested recovery")
        }
    }
}
