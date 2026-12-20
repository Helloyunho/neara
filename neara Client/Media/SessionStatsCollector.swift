//
//  SessionStatsCollector.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

internal import Combine
import Foundation
import os

@MainActor final class SessionStatsCollector: ObservableObject {
    // MARK: - Private Types

    private struct ReceivedVideoSample {
        let receivedAtMicros: UInt64
        let bytes: Int
    }

    private struct LatencySample {
        let presentedAtMicros: UInt64
        let latencyMs: Double
    }

    // MARK: - Private Properties

    private static let bitrateWindowMicros: UInt64 = 1_000_000
    private static let fpsWindowMicros: UInt64 = 1_000_000
    private static let latencyWindowMicros: UInt64 = 2_000_000

    private let connection: NearaConnection
    private let grant: SessionGrant
    private let probeBudget = VideoSubmissionBudget(limit: 4)
    private let clock = ContinuousClock()
    private let startedAt: ContinuousClock.Instant

    private weak var renderer: DisplayRenderer?
    private let audioBufferedMsProvider: () -> Double?

    /// How often the Mac hears about delay and decoded frames.
    private static let videoFeedbackInterval: Duration = .milliseconds(100)

    private let videoFeedbackProvider: () -> VideoFeedback?
    private var videoFeedbackSequenceNumber: UInt32 = 0
    private var videoFeedbackTask: Task<Void, Never>?

    private var clockEstimator = ClockOffsetEstimator()
    private var receivedVideoSamples: [ReceivedVideoSample] = []
    private var presentedTimestamps: [UInt64] = []
    private var latencySamples: [LatencySample] = []
    private var hasReceivedAnyVideo = false
    private var hasPresentedAnyFrame = false
    private var probeSequenceNumber: UInt32 = 0
    private var closed = false

    private var probeTask: Task<Void, Never>?
    private var publishTask: Task<Void, Never>?

    // MARK: - Private Methods

    private static func percentile(_ sorted: [Double], p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }

        let index = Int(ceil(p * Double(sorted.count))) - 1
        let clamped = max(0, min(sorted.count - 1, index))

        return sorted[clamped]
    }

    private func startProbeLoop() {
        let clock = self.clock

        probeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isActive else { return }

                self.sendLatencyProbe()

                do { try await clock.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    private func startVideoFeedbackLoop() {
        let clock = self.clock

        videoFeedbackTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: Self.videoFeedbackInterval) } catch { return }

                guard let self, self.isActive else { return }

                self.sendVideoFeedback()
            }
        }
    }

    private func sendVideoFeedback() {
        guard isActive, let feedback = videoFeedbackProvider() else { return }

        let message = StreamMessage(
            type: .videoFeedback, flags: [], sequenceNumber: videoFeedbackSequenceNumber,
            timestamp: clientMicros(), payload: feedback.serialize())

        videoFeedbackSequenceNumber &+= 1

        do {
            let authorized = try SessionMessageGate.wrapOutgoing(
                message, localRole: .client, connectionID: context.connectionID,
                authorizedConnectionID: context.connectionID, grant: grant)

            connection.sendSessionData(authorized.serialize(), context: context)
        } catch {
            NearaLog.stats.error(
                "Video feedback send failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func startPublishLoop() {
        let clock = self.clock

        publishTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: .milliseconds(500)) } catch { return }

                guard let self, self.isActive else { return }

                self.publishSnapshot()
            }
        }
    }

    private func sendLatencyProbe() {
        guard isActive else { return }

        guard let ticket = probeBudget.acquire() else {
            NearaLog.stats.warning("Probe skipped: budget exhausted")
            return
        }

        let nowMicros = clientMicros()
        let probe = LatencyProbe(clientMicros: nowMicros)

        let message = StreamMessage(
            type: .latencyProbe, flags: [], sequenceNumber: probeSequenceNumber,
            timestamp: nowMicros, payload: probe.serialize())

        probeSequenceNumber &+= 1

        do {
            let authorized = try SessionMessageGate.wrapOutgoing(
                message, localRole: .client, connectionID: context.connectionID,
                authorizedConnectionID: context.connectionID, grant: grant)

            connection.sendSessionData(authorized.serialize(), context: context, ticket: ticket)
        } catch {
            ticket.finish()

            NearaLog.stats.error(
                "Latency probe send failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func publishSnapshot() {
        let now = clientMicros()

        prune(
            &receivedVideoSamples, windowMicros: Self.bitrateWindowMicros, now: now,
            timestamp: \.receivedAtMicros)
        prune(&presentedTimestamps, windowMicros: Self.fpsWindowMicros, now: now, timestamp: \.self)
        prune(
            &latencySamples, windowMicros: Self.latencyWindowMicros, now: now,
            timestamp: \.presentedAtMicros)

        let newHasClockSync = clockEstimator.offsetMicros != nil

        let newRttMs = clockEstimator.bestRttMicros.map { Double($0) / 1000.0 }

        let sortedLatencies = latencySamples.map(\.latencyMs).sorted()

        let newLatencyP50Ms: Double?
        let newLatencyP95Ms: Double?

        if newHasClockSync {
            newLatencyP50Ms = Self.percentile(sortedLatencies, p: 0.50)
            newLatencyP95Ms = Self.percentile(sortedLatencies, p: 0.95)
        } else {
            newLatencyP50Ms = nil
            newLatencyP95Ms = nil
        }

        let newPresentedFps: Int? = hasPresentedAnyFrame ? presentedTimestamps.count : nil

        let newReceivedKbps: Double?

        if hasReceivedAnyVideo {
            let totalBytes = receivedVideoSamples.reduce(0) { $0 + $1.bytes }
            newReceivedKbps = (Double(totalBytes) * 8.0) / 1000.0
        } else {
            newReceivedKbps = nil
        }

        let newSkippedFrames = renderer?.skippedFrameCount ?? 0

        let newAudioBufferedMs = audioBufferedMsProvider()
        let newTransportLabel = connection.transportLabel

        if hasClockSync != newHasClockSync { hasClockSync = newHasClockSync }
        if latencyP50Ms != newLatencyP50Ms { latencyP50Ms = newLatencyP50Ms }
        if latencyP95Ms != newLatencyP95Ms { latencyP95Ms = newLatencyP95Ms }
        if rttMs != newRttMs { rttMs = newRttMs }
        if presentedFps != newPresentedFps { presentedFps = newPresentedFps }
        if receivedKbps != newReceivedKbps { receivedKbps = newReceivedKbps }
        if skippedFrames != newSkippedFrames { skippedFrames = newSkippedFrames }
        if audioBufferedMs != newAudioBufferedMs { audioBufferedMs = newAudioBufferedMs }
        if transportLabel != newTransportLabel { transportLabel = newTransportLabel }
    }

    private func prune<T>(
        _ items: inout [T], windowMicros: UInt64, now: UInt64, timestamp: (T) -> UInt64
    ) {
        let cutoff = now > windowMicros ? now - windowMicros : 0
        items.removeAll { timestamp($0) < cutoff }
    }

    // MARK: - Properties

    let scope: SessionWorkScope

    @Published private(set) var hasClockSync = false

    @Published private(set) var latencyP50Ms: Double?
    @Published private(set) var latencyP95Ms: Double?
    @Published private(set) var rttMs: Double?
    @Published private(set) var presentedFps: Int?
    @Published private(set) var receivedKbps: Double?
    @Published private(set) var skippedFrames: UInt64 = 0

    @Published private(set) var audioBufferedMs: Double?
    @Published private(set) var appliedDisplayMode: DisplayMode?
    @Published private(set) var appliedFrameRate: FrameRatePreference?
    @Published private(set) var appliedCodec: VideoCodec?
    @Published private(set) var appliedIsHDR = false
    @Published private(set) var transportLabel: String?

    var context: SessionContext { scope.context }

    var isActive: Bool { !closed && scope.isActive }

    // MARK: - Initialization

    init(
        scope: SessionWorkScope, connection: NearaConnection, grant: SessionGrant,
        renderer: DisplayRenderer, audioBufferedMsProvider: @escaping () -> Double?,
        videoFeedbackProvider: @escaping () -> VideoFeedback? = { nil }
    ) {
        self.scope = scope
        self.connection = connection
        self.grant = grant
        self.renderer = renderer
        self.audioBufferedMsProvider = audioBufferedMsProvider
        self.videoFeedbackProvider = videoFeedbackProvider
        self.startedAt = ContinuousClock().now

        startProbeLoop()
        startVideoFeedbackLoop()
        startPublishLoop()
    }

    // MARK: - Methods

    func clientMicros() -> UInt64 {
        let elapsed = startedAt.duration(to: clock.now)
        let components = elapsed.components
        let seconds = max(Int64(0), components.seconds)
        let attoseconds = max(Int64(0), components.attoseconds)

        return UInt64(seconds) * 1_000_000 + UInt64(attoseconds) / 1_000_000_000_000
    }

    func recordVideoFrame(bytes: Int, frameTimestamp: UInt64) {
        guard isActive else { return }

        let now = clientMicros()

        hasReceivedAnyVideo = true
        receivedVideoSamples.append(ReceivedVideoSample(receivedAtMicros: now, bytes: bytes))

        prune(
            &receivedVideoSamples, windowMicros: Self.bitrateWindowMicros, now: now,
            timestamp: \.receivedAtMicros)
    }

    func framePresented(frameTimestamp: UInt64) {
        guard isActive else { return }

        let now = clientMicros()

        hasPresentedAnyFrame = true
        presentedTimestamps.append(now)
        prune(&presentedTimestamps, windowMicros: Self.fpsWindowMicros, now: now, timestamp: \.self)

        if let offset = clockEstimator.offsetMicros, let signedNow = Int64(exactly: now),
            let signedFrame = Int64(exactly: frameTimestamp)
        {
            let (estimatedHostNow, addOverflow) = signedNow.addingReportingOverflow(offset)

            if !addOverflow {
                let (latencyMicros, subOverflow) = estimatedHostNow.subtractingReportingOverflow(
                    signedFrame)

                if !subOverflow {
                    let latencyMs = max(0.0, Double(latencyMicros) / 1000.0)

                    latencySamples.append(
                        LatencySample(presentedAtMicros: now, latencyMs: latencyMs))

                    prune(
                        &latencySamples, windowMicros: Self.latencyWindowMicros, now: now,
                        timestamp: \.presentedAtMicros)
                }
            }
        }
    }

    func receiveLatencyProbeReply(_ message: StreamMessage) {
        guard isActive else { return }

        guard let reply = LatencyProbeReply.deserialize(message.payload) else {
            NearaLog.stats.warning("Ignoring malformed latency probe reply")
            return
        }

        let receiveMicros = clientMicros()

        guard receiveMicros >= reply.clientMicros else {
            NearaLog.stats.warning("Ignoring probe reply with future timestamp")
            return
        }

        clockEstimator.add(
            clientSend: reply.clientMicros, clientReceive: receiveMicros,
            hostMicros: reply.hostCaptureMicros)
    }

    func updateAppliedDisplayConfiguration(_ applied: DisplayConfigurationApplied) {
        if appliedDisplayMode != applied.mode { appliedDisplayMode = applied.mode }

        if appliedFrameRate != applied.frameRate { appliedFrameRate = applied.frameRate }

        if appliedCodec != applied.codec { appliedCodec = applied.codec }
        let isHDR = applied.isHDR ?? false
        if appliedIsHDR != isHDR { appliedIsHDR = isHDR }
    }

    func close() {
        guard !closed else { return }

        closed = true

        probeTask?.cancel()
        probeTask = nil

        videoFeedbackTask?.cancel()
        videoFeedbackTask = nil

        publishTask?.cancel()
        publishTask = nil

        probeBudget.close()
    }
}
