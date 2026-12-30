//
//  HostSession.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import CoreFoundation
import CoreGraphics
import CoreHID
import CoreMedia
import CoreVideo
import Foundation
import Observation
import ScreenCaptureKit
import os

enum HostSessionResourceAction: Equatable, Sendable {
    case createDisplay
    case destroyDisplay
    case createKeyboard
    case releaseAndDestroyKeyboard
    case startAudio
    case stopAudio
    case enableTouch
    case disableTouch
}

struct HostSessionResourcePlan: Equatable, Sendable {
    static let empty = HostSessionResourcePlan(
        display: false, keyboard: false, audio: false, touch: false)

    var display: Bool
    var keyboard: Bool
    var audio: Bool
    var touch: Bool

    static func plan(for caps: SessionCapabilities) -> Self {
        HostSessionResourcePlan(
            display: caps.contains(.videoStreaming), keyboard: caps.contains(.keyboardInput),
            audio: caps.contains(.audioStreaming), touch: caps.contains(.touchInput))
    }

    func transition(to target: Self) -> [HostSessionResourceAction] {
        var actions: [HostSessionResourceAction] = []

        // Releases before destroys.
        if keyboard && !target.keyboard { actions.append(.releaseAndDestroyKeyboard) }
        if audio && !target.audio { actions.append(.stopAudio) }
        if touch && !target.touch { actions.append(.disableTouch) }
        if display && !target.display { actions.append(.destroyDisplay) }

        // Display created before capture/audio/input.
        if !display && target.display { actions.append(.createDisplay) }
        if !keyboard && target.keyboard { actions.append(.createKeyboard) }
        if !audio && target.audio { actions.append(.startAudio) }
        if !touch && target.touch { actions.append(.enableTouch) }

        return actions
    }
}

enum HostSessionError: Error {
    case displayCreationFailed
    case displayModeCreationFailed
    case displaySettingsRejected
    case displayUUIDUnavailable
    case sessionEnded
    case invalidState
}

@MainActor @Observable final class HostSession {
    // MARK: - Private Properties

    @ObservationIgnored private var lifecycleTask: Task<Void, Never>?
    @ObservationIgnored private var startupTask: Task<Void, Error>?
    @ObservationIgnored private var cancelActiveOperation: (() -> Void)?
    @ObservationIgnored private var endTask: Task<Void, Never>?

    // MARK: - Private Methods

    private static func configurationCandidates(for request: DisplayConfigurationRequest) throws
        -> [(mode: DisplayMode, frameRate: FrameRatePreference)]
    {
        let startingMode = try DisplayModeCalculator.bestMode(
            pointWidth: request.pointWidth, pointHeight: request.pointHeight,
            requested: request.scale)

        var candidates: [(DisplayMode, FrameRatePreference)] = []
        var scale: DisplayScale? = startingMode.scale

        while let currentScale = scale {
            if let mode = try? DisplayModeCalculator.mode(
                pointWidth: request.pointWidth, pointHeight: request.pointHeight,
                scale: currentScale)
            {
                var fps: FrameRatePreference? = request.frameRate
                while let currentFPS = fps {
                    candidates.append((mode, currentFPS))
                    fps = currentFPS.fallback
                }
            }

            scale = currentScale.fallback
        }

        guard !candidates.isEmpty else { throw DisplayModeError.exceedsMaximumPixelDimension }

        return candidates
    }

    private func pushBitratePolicy(_ preference: BitratePreference, ceiling: Int) {
        activeVideoSender?.updateBitratePolicy(
            controller: BitratePolicy.controller(for: preference, ceiling: ceiling),
            fixedBitRate: BitratePolicy.fixedRate(for: preference, ceiling: ceiling))
    }

    private func record(
        _ candidate: (mode: DisplayMode, frameRate: FrameRatePreference),
        bitratePreference: BitratePreference, hostCeiling: Int
    ) {
        currentDisplayMode = candidate.mode
        currentFrameRate = candidate.frameRate
        currentBitratePreference = bitratePreference
        currentMaximumBitRate = BitratePolicy.effectiveMaximumBitRate(
            for: bitratePreference, ceiling: hostCeiling)
    }

    private func logFallback(
        _ candidate: (mode: DisplayMode, frameRate: FrameRatePreference), error: Error,
        action: String
    ) {
        NearaLog.session.warning(
            "Display \(action, privacy: .public) failed \(candidate.mode.pixelWidth, privacy: .public)x\(candidate.mode.pixelHeight, privacy: .public)@\(candidate.frameRate.rawValue, privacy: .public): \(String(describing: error), privacy: .public) - trying fallback"
        )
    }

    private func performInitialStart(
        candidates: [(mode: DisplayMode, frameRate: FrameRatePreference)],
        bitratePreference: BitratePreference, hostCeiling: Int, codecCandidates: [VideoCodec],
        wantsHDR: Bool
    ) async throws -> (mode: DisplayMode, frameRate: FrameRatePreference) {
        guard !isEnded, scope.isActive else { throw HostSessionError.sessionEnded }

        isStarting = true
        defer { isStarting = false }

        var lastError: Error?

        for candidate in candidates {
            guard !isEnded, scope.isActive else {
                if !isEnded { await teardownAllResources() }
                throw CancellationError()
            }

            do {
                let targetPlan = HostSessionResourcePlan.plan(for: grant.grantedCapabilities)
                let actions = activePlan.transition(to: targetPlan)

                if activePlan.display, let existing = displayBundle,
                    existing.mode != candidate.mode || existing.frameRate != candidate.frameRate
                {
                    try await existing.apply(mode: candidate.mode, frameRate: candidate.frameRate)
                }

                for action in actions {
                    guard !isEnded, scope.isActive else { throw CancellationError() }

                    switch action {
                    case .createDisplay:
                        try await performCreateDisplay(
                            mode: candidate.mode, frameRate: candidate.frameRate)

                    case .createKeyboard: await performCreateKeyboard()

                    case .startAudio:
                        // Initial audio is attached directly when
                        // starting the capture stream below.
                        break

                    case .enableTouch: try performEnableTouch()

                    case .releaseAndDestroyKeyboard: await performReleaseAndDestroyKeyboard()

                    case .stopAudio: performStopAudio()

                    case .disableTouch: await performDisableTouch()

                    case .destroyDisplay: await performDestroyDisplay()
                    }
                }

                guard !isEnded, scope.isActive else { throw CancellationError() }

                try await performStartCapture(
                    mode: candidate.mode, frameRate: candidate.frameRate,
                    includeAudio: targetPlan.audio, bitratePreference: bitratePreference,
                    hostCeiling: hostCeiling, codecCandidates: codecCandidates, wantsHDR: wantsHDR)

                record(candidate, bitratePreference: bitratePreference, hostCeiling: hostCeiling)
                isStarted = true

                return candidate
            } catch {
                if error is CancellationError || isEnded || !scope.isActive {
                    if !isEnded { await teardownAllResources() }
                    throw error
                }

                lastError = error
                logFallback(candidate, error: error, action: "start")
            }
        }

        if !isEnded { await teardownAllResources() }

        throw lastError ?? HostSessionError.displaySettingsRejected
    }

    private func performReconfigure(
        candidates: [(mode: DisplayMode, frameRate: FrameRatePreference)],
        bitratePreference: BitratePreference, hostCeiling: Int, codecCandidates: [VideoCodec],
        wantsHDR: Bool
    ) async throws -> (mode: DisplayMode, frameRate: FrameRatePreference) {
        guard !isEnded, scope.isActive, isStarted, let bundle = displayBundle else {
            throw HostSessionError.invalidState
        }

        let includeAudio = activePlan.audio
        await stopScreenCaptureAndWait(preserveTimebase: true)

        var lastError: Error?

        for candidate in candidates {
            guard !isEnded, scope.isActive else { throw HostSessionError.sessionEnded }

            do {
                try await bundle.apply(mode: candidate.mode, frameRate: candidate.frameRate)

                try await performStartCapture(
                    mode: candidate.mode, frameRate: candidate.frameRate,
                    includeAudio: includeAudio, bitratePreference: bitratePreference,
                    hostCeiling: hostCeiling, codecCandidates: codecCandidates, wantsHDR: wantsHDR)

                record(candidate, bitratePreference: bitratePreference, hostCeiling: hostCeiling)

                return candidate
            } catch {
                if error is CancellationError || isEnded || !scope.isActive { throw error }

                lastError = error
                logFallback(candidate, error: error, action: "reconfigure")
            }
        }

        throw lastError ?? HostSessionError.displaySettingsRejected
    }

    private func enqueueLifecycleOperation(_ operation: @escaping @MainActor () async -> Void) async
    {
        let previous = lifecycleTask
        let next = Task { @MainActor in
            if let previous { await previous.value }

            await operation()
        }

        lifecycleTask = next
        await next.value
    }

    private func teardownAllResources() async {
        stopInputWatchdog()

        // Buttons first: nothing may stay held while the display winds down.
        await gamepadDevices.removeAll()

        await stopScreenCaptureAndWait()

        // Release whatever exists, including partially provisioned resources.
        if keyboardDevice != nil { await performReleaseAndDestroyKeyboard() }

        if activeAudioSender != nil || audioCaptureOutput != nil { performStopAudio() }

        if remoteTouchAdmission != nil || touchCleanupTask != nil { await performDisableTouch() }

        if displayBundle != nil { await performDestroyDisplay() }

        activePlan = .empty
        isStarted = false
    }

    // MARK: - Types

    typealias SendSessionData = (Data, SessionContext, VideoSubmissionBudget.Ticket?) -> Void

    // MARK: - Properties

    let id: UUID
    let peer: TrustedDevice
    let context: SessionContext
    let scope: SessionWorkScope
    let settings: HostSettings
    let sendSessionData: SendSessionData
    let onFatalError: (String) -> Void
    let touchReceiver = TouchReceiver()
    let touchFallbackReceiver = TouchFallbackReceiver()
    let stylusReceiver = StylusReceiver()
    let stylusEventPoster = StylusEventPoster()
    let mouseReceiver = MouseReceiver()
    let mouseEventPoster = MouseEventPoster()
    let gamepadDevices: SessionGamepadDevices
    let maximumPendingTouchReports = 64
    let inputSilenceLimit: Duration = .seconds(2)

    private(set) var grant: SessionGrant
    var activePlan: HostSessionResourcePlan = .empty

    private(set) var currentDisplayMode: DisplayMode?
    private(set) var currentFrameRate: FrameRatePreference = .fps60
    var currentCodec: VideoCodec = .hevc
    var currentIsHDR = false
    var clientRequestsHDR = false

    private(set) var currentBitratePreference: BitratePreference = .auto

    private(set) var currentMaximumBitRate: Int = HostSettings.defaultMaximumBitRate

    private(set) var isStarted = false
    private(set) var isEnded = false
    var displayBundle: SessionDisplay?
    let privacyCurtain = DisplayPrivacyCurtain()

    /// What the session shows. It is set when the session starts and kept until it ends.
    var displaySource: DisplaySource = .extended
    var mirrorDisplayID: UInt32?
    var isMirroredDisplayDimmed: Bool { privacyCurtain.isActive }

    /// Where the Mac's screen sits in the video, when the picture has bars.
    private(set) var inputLetterbox: CanvasLetterbox?
    private var lastReportedMirrorDisplays: [MirrorDisplay]?
    private var lastReportedDimmed = false

    /// Whether the iPad or the Mac last asked for the mirrored display to be dark or lit.
    private var wantsMirroredDisplayDimmed = false

    /// Input is dropped while the session moves to another display.
    private(set) var isSwitchingDisplay = false

    /// Called when the picture changes for a reason other than an iPad's request.
    @ObservationIgnored var onDisplayChanged: ((DisplayConfigurationApplied) -> Void)?

    var touchDevice: HIDVirtualDevice? { displayBundle?.touchDevice }

    var keyboardDevice: SessionKeyboardDevice?
    var isProvisioningKeyboard = false

    var captureStream: SCStream?
    /// `SCStream` doesn't keep its delegate alive.
    @ObservationIgnored var captureStreamDelegate: CaptureStreamDelegate?
    var captureOutput: DisplayCaptureOutput?
    var isVideoPaused = false
    var audioCaptureOutput: AudioCaptureOutput?
    var captureOperationID: UUID?
    var captureTask: Task<Error?, Never>?
    var activeVideoSender: SessionVideoSender?
    var activeAudioSender: SessionAudioSender?
    /// Receives the iPad's microphone while `.microphone` is granted.
    var microphoneSink: (any MicrophoneSink)?
    private var microphoneReceiver: MicrophoneReceiver?
    var activeCaptureTimebase: CaptureTimebase?
    var latencyProbeReplySequence: UInt32 = 0
    var gamepadRumbleSequence: UInt32 = 0

    @ObservationIgnored var cachedStylusDisplayBounds:
        (displayID: CGDirectDisplayID, bounds: CGRect, updatedAt: ContinuousClock.Instant)?
    var remoteTouchAdmission: SessionTouchAdmission?
    var touchDispatchTask: Task<Void, Never>?
    var pendingTouchReports: [Data] = []

    var touchDispatchFailed = false

    var touchCleanupTask: Task<Void, Never>?
    var isTouchCleanupInProgress = false

    @ObservationIgnored var lastClientMessageAt: ContinuousClock.Instant?
    @ObservationIgnored var inputWatchdogTask: Task<Void, Never>?
    @ObservationIgnored var inputReleasedByWatchdog = false
    var isStarting = false

    // MARK: - Initialization

    init(
        peer: TrustedDevice, grant: SessionGrant, scope: SessionWorkScope, settings: HostSettings,
        sendSessionData: @escaping SendSessionData,
        onFatalError: @escaping (String) -> Void = { _ in },
        gamepadBackend: (any VirtualGamepadBackend)? = nil
    ) {
        self.id = grant.sessionID
        self.peer = peer
        self.context = scope.context
        self.grant = grant
        self.scope = scope
        self.settings = settings
        self.sendSessionData = sendSessionData
        self.onFatalError = onFatalError
        self.gamepadDevices = SessionGamepadDevices(
            backend: gamepadBackend ?? CoreHIDGamepadBackend())

        gamepadDevices.onRumble = { [weak self] rumble in self?.sendGamepadRumble(rumble) }
    }

    // MARK: - Methods

    static func virtualDisplayName(for deviceName: String) -> String { "neara - \(deviceName)" }

    var mirroredDisplayID: UInt32? { displaySource == .mirror ? displayBundle?.displayID : nil }

    var mirrorDisplayList: [MirrorDisplay]? {
        displaySource == .mirror ? SessionDisplay.mirrorableDisplays() : nil
    }

    func setInputLetterbox(_ letterbox: CanvasLetterbox?) {
        inputLetterbox = letterbox
        touchReceiver.letterbox = letterbox
    }

    func setInputDisplayRotation(_ rotation: DisplayRotation) {
        touchReceiver.displayRotation = rotation
    }

    func setVideoPaused(_ paused: Bool) {
        guard isVideoPaused != paused else { return }

        isVideoPaused = paused
        captureOutput?.setPaused(paused)

        if !paused { requestKeyframe() }

        NearaLog.video.info("Video \(paused ? "paused" : "resumed", privacy: .public) by client")
    }

    func updatePrivacyCurtain(enabled: Bool) {
        wantsMirroredDisplayDimmed = enabled

        if enabled, displaySource == .mirror, let displayID = displayBundle?.displayID {
            privacyCurtain.apply(displayID: displayID)
        } else {
            privacyCurtain.restore()
        }
    }

    /// Lights the mirrored display again at the request of someone at the Mac.
    func restoreMirroredDisplay() {
        updatePrivacyCurtain(enabled: false)

        if let applied = reportDisplay(mirrorDisplays: mirrorDisplayList) {
            onDisplayChanged?(applied)
        }
    }

    /// Describes the current display for the iPad and remembers what it was told.
    private func reportDisplay(mirrorDisplays: [MirrorDisplay]?) -> DisplayConfigurationApplied? {
        guard let mode = currentDisplayMode else { return nil }

        lastReportedMirrorDisplays = mirrorDisplays
        lastReportedDimmed = isMirroredDisplayDimmed

        return DisplayConfigurationApplied(
            mode: mode, frameRate: currentFrameRate, maximumBitRate: currentMaximumBitRate,
            codec: currentCodec, source: displaySource, mirroredDisplayID: mirroredDisplayID,
            mirrorDisplays: mirrorDisplays, isHDR: currentIsHDR,
            isMirroredDisplayDimmed: isMirroredDisplayDimmed)
    }

    /// Moves a session whose mirrored display was unplugged to the main one.
    /// Waits first, because displays also drop out for a moment when they
    /// wake or change resolution.
    func replaceMissingMirroredDisplay() async {
        try? await Task.sleep(for: .seconds(1))

        await enqueueLifecycleOperation {
            guard !self.isEnded, self.scope.isActive, self.isStarted,
                let missing = self.mirroredDisplayID, CGDisplayIsOnline(missing) == 0,
                let mode = self.currentDisplayMode
            else { return }

            NearaLog.display.info(
                "Mirrored display \(missing, privacy: .public) is gone; moving to the main one")

            self.isSwitchingDisplay = true
            defer { self.isSwitchingDisplay = false }

            let hadTouch = self.activePlan.touch
            let hadAudio = self.activePlan.audio

            await self.stopScreenCaptureAndWait(preserveTimebase: true)
            await self.performDisableTouch()
            await self.performDestroyDisplay()

            self.mirrorDisplayID = nil
            self.cachedStylusDisplayBounds = nil

            do {
                try await self.performCreateDisplay(mode: mode, frameRate: self.currentFrameRate)

                if hadTouch { try self.performEnableTouch() }

                try await self.performStartCapture(
                    mode: mode, frameRate: self.currentFrameRate, includeAudio: hadAudio,
                    bitratePreference: self.currentBitratePreference,
                    hostCeiling: self.settings.maximumBitRate,
                    codecCandidates: [self.currentCodec], wantsHDR: self.clientRequestsHDR)
            } catch {
                if !self.isEnded { self.onFatalError("No display left to mirror: \(error)") }
                return
            }

            self.updatePrivacyCurtain(enabled: self.wantsMirroredDisplayDimmed)

            if let applied = self.reportDisplay(mirrorDisplays: self.mirrorDisplayList) {
                self.onDisplayChanged?(applied)
            }
        }
    }

    /// Capture stopped by itself: the display went away, or someone chose Stop
    /// Sharing in the menu bar.
    func captureDidStop(_ stoppedStream: ObjectIdentifier, reason: String) async {
        func isCurrent() -> Bool {
            !isEnded && captureStream.map(ObjectIdentifier.init) == stoppedStream
        }

        guard isCurrent() else { return }

        NearaLog.video.error("Capture stopped: \(reason, privacy: .public)")

        await replaceMissingMirroredDisplay()

        if isCurrent() { onFatalError("Capture stopped: \(reason)") }
    }

    func applyDisplayConfiguration(_ request: DisplayConfigurationRequest) async throws
        -> DisplayConfigurationApplied
    {
        guard !isEnded else { throw HostSessionError.sessionEnded }

        if !isStarted {
            displaySource = request.source ?? .extended
            mirrorDisplayID = request.mirrorDisplayID
        }

        let candidates = try Self.configurationCandidates(for: request)
        let codecCandidates = VideoCodecNegotiator.negotiatedCandidates(
            clientSupported: request.supportedCodecs,
            serverSupported: VideoCodecCapabilities.supportedEncodeCodecs())
        let hostCeiling = settings.maximumBitRate
        let effectiveMaxBitRate = BitratePolicy.effectiveMaximumBitRate(
            for: request.bitrate, ceiling: hostCeiling)

        let wantsHDR = request.supportsHDR ?? false
        let wantsDimmed = request.dimMirroredDisplay ?? false
        let previous = lifecycleTask
        let work = Task<DisplayConfigurationApplied, Error> { @MainActor in

            if let previous { await previous.value }

            guard !self.isEnded, self.scope.isActive else { throw HostSessionError.sessionEnded }

            let applied: (mode: DisplayMode, frameRate: FrameRatePreference)

            if !self.isStarted {
                self.clientRequestsHDR = wantsHDR
                applied = try await self.performInitialStart(
                    candidates: candidates, bitratePreference: request.bitrate,
                    hostCeiling: hostCeiling, codecCandidates: codecCandidates, wantsHDR: wantsHDR)
            } else if let first = candidates.first, self.currentDisplayMode == first.mode,
                self.currentFrameRate == first.frameRate,
                codecCandidates.contains(self.currentCodec),
                self.clientRequestsHDR == wantsHDR
            {
                if self.currentBitratePreference != request.bitrate
                    || self.currentMaximumBitRate != effectiveMaxBitRate
                {
                    self.pushBitratePolicy(request.bitrate, ceiling: hostCeiling)
                    self.currentBitratePreference = request.bitrate
                    self.currentMaximumBitRate = effectiveMaxBitRate
                }

                applied = first
            } else {
                self.clientRequestsHDR = wantsHDR
                applied = try await self.performReconfigure(
                    candidates: candidates, bitratePreference: request.bitrate,
                    hostCeiling: hostCeiling, codecCandidates: codecCandidates, wantsHDR: wantsHDR)
            }

            self.updatePrivacyCurtain(enabled: wantsDimmed)

            let displays = self.mirrorDisplayList
            self.lastReportedMirrorDisplays = displays
            self.lastReportedDimmed = self.isMirroredDisplayDimmed

            return DisplayConfigurationApplied(
                mode: applied.mode, frameRate: applied.frameRate,
                maximumBitRate: effectiveMaxBitRate, codec: self.currentCodec,
                source: self.displaySource, mirroredDisplayID: self.mirroredDisplayID,
                mirrorDisplays: displays, isHDR: self.currentIsHDR,
                isMirroredDisplayDimmed: self.isMirroredDisplayDimmed)
        }

        cancelActiveOperation = { work.cancel() }
        startupTask = Task<Void, Error> { @MainActor in _ = try await work.value }
        lifecycleTask = Task { @MainActor in _ = try? await work.value }

        return try await work.value
    }

    func applyCapabilities(_ capabilities: SessionCapabilities) {
        grant = SessionGrant(
            version: grant.version, sessionID: grant.sessionID, requestID: grant.requestID,
            pairingRequestID: grant.pairingRequestID, grantedCapabilities: capabilities)

        if !capabilities.contains(.microphone) { stopMicrophone() }

        guard !isEnded else { return }

        Task { @MainActor [weak self] in
            await self?.reconcileCapabilities()
        }
    }

    private func reconcileCapabilities() async {
        await enqueueLifecycleOperation {
            guard !self.isEnded, self.scope.isActive else { return }

            let capabilities = self.grant.grantedCapabilities

            if capabilities.contains(.gamepad) {
                self.gamepadDevices.startAccepting()
            } else {
                await self.gamepadDevices.removeAll()
            }

            guard !self.isEnded, self.scope.isActive, self.isStarted else { return }

            let targetPlan = HostSessionResourcePlan.plan(for: capabilities)
            let actions = self.activePlan.transition(to: targetPlan)

            for action in actions {
                guard !self.isEnded, self.scope.isActive else { return }

                switch action {
                case .releaseAndDestroyKeyboard: await self.performReleaseAndDestroyKeyboard()

                case .stopAudio: self.performStopAudio()

                case .disableTouch: await self.performDisableTouch()

                case .destroyDisplay:
                    await self.stopScreenCaptureAndWait()
                    await self.performDestroyDisplay()

                case .createDisplay:
                    if let mode = self.currentDisplayMode {
                        try? await self.performCreateDisplay(
                            mode: mode, frameRate: self.currentFrameRate)
                    }

                case .createKeyboard: await self.performCreateKeyboard()

                case .startAudio: await self.performStartAudio()

                case .enableTouch: try? self.performEnableTouch()
                }
            }
        }
    }

    func applyHostBitrateCeiling(_ hostCeiling: Int) -> DisplayConfigurationApplied? {
        guard !isEnded, isStarted, scope.isActive else { return nil }

        let effectiveMaxBitRate = BitratePolicy.effectiveMaximumBitRate(
            for: currentBitratePreference, ceiling: hostCeiling)

        if currentMaximumBitRate != effectiveMaxBitRate {
            pushBitratePolicy(currentBitratePreference, ceiling: hostCeiling)
            currentMaximumBitRate = effectiveMaxBitRate
        }

        return reportDisplay(mirrorDisplays: mirrorDisplayList)
    }

    func handleScreenParametersChanged(mirrorDisplays: [MirrorDisplay])
        -> DisplayConfigurationApplied?
    {
        guard !isEnded, isStarted, scope.isActive else { return nil }

        cachedStylusDisplayBounds = nil
        if let bundle = displayBundle {
            setInputDisplayRotation(DisplayRotation(degrees: CGDisplayRotation(bundle.displayID)))
        }

        if displaySource == .mirror {
            let isMissing = mirroredDisplayID.map { CGDisplayIsOnline($0) == 0 } ?? false

            Task { @MainActor [weak self] in
                if isMissing {
                    await self?.replaceMissingMirroredDisplay()
                } else {
                    await self?.updateMirrorStreamLetterbox()
                }
            }
        }

        guard displaySource == .mirror,
            lastReportedMirrorDisplays != mirrorDisplays
                || lastReportedDimmed != isMirroredDisplayDimmed
        else { return nil }

        NearaLog.display.info(
            "Mirrored displays changed (\(mirrorDisplays.count, privacy: .public) displays)")

        return reportDisplay(mirrorDisplays: mirrorDisplays)
    }

    func end() async {
        if let existing = endTask {
            await existing.value
            return
        }

        isEnded = true

        // Synchronously halt outgoing senders, watchdog,
        // incoming touch callbacks, and in-flight startup.
        privacyCurtain.restore()
        stopInputWatchdog()
        activeVideoSender?.close()
        activeAudioSender?.close()
        stopMicrophone()
        gamepadDevices.stopAccepting()
        touchReceiver.onReport = nil
        pendingTouchReports.removeAll()
        cancelActiveOperation?()
        cancelActiveOperation = nil
        startupTask?.cancel()
        captureTask?.cancel()

        let task = Task { @MainActor in
            if let pending = self.lifecycleTask { await pending.value }

            self.startupTask = nil
            self.lifecycleTask = nil

            await self.teardownAllResources()
        }

        endTask = task
        await task.value
    }

    /// Messages that fail the capability check were already dropped by the
    /// caller; this additionally ignores frames after the grant changed.
    func handleMicrophone(_ message: StreamMessage) {
        guard !isEnded, grant.grantedCapabilities.contains(.microphone), let microphoneSink else {
            return
        }

        switch message.type {
        case .microphoneConfiguration:
            let receiver = microphoneReceiver ?? MicrophoneReceiver(sink: microphoneSink)

            if receiver.configure(with: message.payload) { microphoneReceiver = receiver }

        case .microphoneFrame: microphoneReceiver?.receive(message)

        default: break
        }
    }

    func stopMicrophone() {
        microphoneReceiver?.stop()
        microphoneReceiver = nil
    }

    /// Synchronously closes the active audio sender and output
    /// before queuing a permissionChangeResult that removes audio.
    func stopAudioImmediately() {
        if let sender = activeAudioSender {
            activeAudioSender = nil
            sender.close()
        }

        if let output = audioCaptureOutput {
            audioCaptureOutput = nil
            output.shutdown()

            if let stream = captureStream { try? stream.removeStreamOutput(output, type: .audio) }
        }
    }
}
