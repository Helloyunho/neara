//
//  HostSession+Capture.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import os

/// Reports a stream that stops without being asked to.
nonisolated final class CaptureStreamDelegate: NSObject, SCStreamDelegate {
    private let onStop: @Sendable (ObjectIdentifier, String) -> Void

    init(onStop: @escaping @Sendable (ObjectIdentifier, String) -> Void) { self.onStop = onStop }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onStop(ObjectIdentifier(stream), String(describing: error))
    }
}

// MARK: - Resource actions

extension HostSession {
    func performCreateDisplay(mode: DisplayMode, frameRate: FrameRatePreference) async throws {
        // A session keeps the source it started with; changing it takes a new session.
        if let existing = displayBundle {
            if existing.mode != mode || existing.frameRate != frameRate {
                try await existing.apply(mode: mode, frameRate: frameRate)
            }
            activePlan.display = true
            return
        }

        let bundle: SessionDisplay

        switch displaySource {
        case .extended:
            bundle = try await SessionDisplay.create(
                name: Self.virtualDisplayName(for: peer.card.deviceName),
                serial: VirtualDisplaySerial.forDevice(
                    fingerprint: peer.card.certificateFingerprint), mode: mode,
                frameRate: frameRate)

        case .mirror:
            bundle = try await SessionDisplay.createMirror(
                displayID: mirrorDisplayID, mode: mode, frameRate: frameRate)
        }

        guard !isEnded, scope.isActive else { throw CancellationError() }

        displayBundle = bundle
        activePlan.display = true
    }

    func performDestroyDisplay() async {
        activePlan.display = false
        // Dropping `displayBundle` releases CGVirtualDisplay and HIDVirtualDevice.
        privacyCurtain.restore()
        displayBundle = nil
        setInputLetterbox(nil)
        setInputDisplayRotation(.degrees0)
    }

    func performCreateKeyboard() async {
        guard !isEnded, scope.isActive else { return }

        if let existing = keyboardDevice, existing.state == .owned, existing.context == context {
            activePlan.keyboard = true
            return
        }

        let keyboard = SessionKeyboardDevice()
        keyboardDevice = keyboard
        isProvisioningKeyboard = true

        await keyboard.prepareAndWait()

        isProvisioningKeyboard = false

        guard !isEnded, scope.isActive, grant.grantedCapabilities.contains(.keyboardInput) else {
            await keyboard.releaseAndDestroy(context: context)
            if keyboardDevice === keyboard { keyboardDevice = nil }
            return
        }

        do {
            try keyboard.acquire(scope: scope) { [weak self] failedContext, reason in
                guard let self, !self.isEnded, self.context == failedContext else { return }

                self.onFatalError("Keyboard dispatch failed: \(reason)")
            }

            activePlan.keyboard = true
        } catch {
            NearaLog.video.error(
                "Keyboard re-acquire failed: \(String(describing: error), privacy: .public)")
            await keyboard.releaseAndDestroy(context: context)
            if keyboardDevice === keyboard { keyboardDevice = nil }
        }
    }

    func performReleaseAndDestroyKeyboard() async {
        activePlan.keyboard = false

        guard let keyboard = keyboardDevice else { return }

        await keyboard.releaseAndDestroy(context: context)

        if keyboardDevice === keyboard { keyboardDevice = nil }
    }

    func performStartAudio() async {
        guard !isEnded, scope.isActive, activeAudioSender == nil, audioCaptureOutput == nil,
            let stream = captureStream, let timebase = activeCaptureTimebase,
            let mode = currentDisplayMode
        else { return }

        let audioSender = SessionAudioSender(
            scope: scope, grant: grant, sendSessionData: sendSessionData
        ) { [weak self] reason in
            Task { @MainActor [weak self] in
                guard let self else { return }

                NearaLog.video.error("Audio stream failed: \(reason, privacy: .public)")

                self.performStopAudio()
            }
        }

        let createdAudioOutput = AudioCaptureOutput(
            scope: scope, timebase: timebase,
            onEncodedMessage: { message in audioSender.send(message) },
            onFailure: { [weak self] reason in
                Task { @MainActor [weak self] in
                    guard let self else { return }

                    NearaLog.video.error("Audio capture failed: \(reason, privacy: .public)")

                    self.stopRemoteAudio(matching: audioSender)
                }
            })

        do {
            try stream.addStreamOutput(
                createdAudioOutput, type: .audio,
                sampleHandlerQueue: DispatchQueue(label: "dev.neara.audio", qos: .userInitiated))
        } catch {
            NearaLog.video.error(
                "Failed to attach audio output: \(String(describing: error), privacy: .public)")
            audioSender.close()
            createdAudioOutput.shutdown()
            return
        }

        activeAudioSender = audioSender
        audioCaptureOutput = createdAudioOutput

        let config = makeStreamConfiguration(
            mode: mode, frameRate: currentFrameRate, codec: currentCodec, includeAudio: true,
            letterbox: inputLetterbox, isHDR: currentIsHDR)

        do {
            try await stream.updateConfiguration(config)

            guard !isEnded, captureStream === stream, activeAudioSender === audioSender,
                scope.isActive
            else {
                stopRemoteAudio(matching: audioSender)
                return
            }

            activePlan.audio = true
            NearaLog.video.info("Dynamic audio capture enabled")
        } catch {
            NearaLog.video.error(
                "Failed to enable audio capture: \(String(describing: error), privacy: .public)")
            stopRemoteAudio(matching: audioSender)
        }
    }

    func performStopAudio() {
        activePlan.audio = false
        stopAudioImmediately()
    }

    func stopRemoteAudio(matching sender: SessionAudioSender) {
        sender.close()

        guard activeAudioSender === sender else { return }

        activeAudioSender = nil
        activePlan.audio = false

        if let output = audioCaptureOutput {
            audioCaptureOutput = nil
            output.shutdown()

            if let stream = captureStream { try? stream.removeStreamOutput(output, type: .audio) }
        }
    }
}

extension HostSession {
    static func capturePixelFormat(for codec: VideoCodec) -> OSType {
        switch codec {
        case .hevc42210, .hevc10Bit:
            return kCVPixelFormatType_32BGRA
        case .hevc, .h264:
            return kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }
    }

    /// Apple Silicon's hardware HEVC 4:2:2 10-bit pipeline corrupts the
    /// rightmost partial CTU column when width is not a multiple of 16.
    static func captureDimensions(for mode: DisplayMode, codec: VideoCodec) -> (
        width: Int, height: Int
    ) {
        let rawWidth = Int(mode.pixelWidth)
        let rawHeight = Int(mode.pixelHeight)
        guard codec == .hevc42210 else { return (rawWidth, rawHeight) }
        return (max(16, rawWidth & ~15), max(16, rawHeight & ~15))
    }

    static func displaySupportsHDR(_ displayID: CGDirectDisplayID) -> Bool {
        guard
            let screen = NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                    .uint32Value == displayID
            })
        else { return false }
        return screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1.0
    }

    func makeStreamConfiguration(
        mode: DisplayMode, frameRate: FrameRatePreference, codec: VideoCodec, includeAudio: Bool,
        letterbox: CanvasLetterbox?, isHDR: Bool
    ) -> SCStreamConfiguration {
        let captureSize = Self.captureDimensions(for: mode, codec: codec)
        let config: SCStreamConfiguration
        if isHDR {
            config = SCStreamConfiguration(preset: .captureHDRStreamCanonicalDisplay)
        } else {
            config = SCStreamConfiguration()
            config.pixelFormat = Self.capturePixelFormat(for: codec)
        }
        config.width = captureSize.width
        config.height = captureSize.height
        if let letterbox {
            let canvas = CGSize(width: captureSize.width, height: captureSize.height)
            config.destinationRect = letterbox.pixelRect(in: canvas)
        }
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(frameRate.rawValue))
        config.queueDepth = frameRate == .fps120 ? 4 : 3
        config.showsCursor = true
        config.capturesAudio = includeAudio
        if includeAudio {
            config.sampleRate = 48000
            config.channelCount = 2
            config.excludesCurrentProcessAudio = true
        }
        return config
    }

    func updateMirrorStreamLetterbox() async {
        guard !isEnded, scope.isActive, displaySource == .mirror, let bundle = displayBundle,
            let stream = captureStream, let mode = currentDisplayMode
        else { return }

        let displaySize = CGDisplayBounds(bundle.displayID).size
        guard displaySize.width > 0, displaySize.height > 0 else { return }

        let captureSize = Self.captureDimensions(for: mode, codec: currentCodec)
        let canvas = CGSize(width: captureSize.width, height: captureSize.height)
        let newLetterbox = CanvasLetterbox(display: displaySize, canvas: canvas)

        guard newLetterbox != inputLetterbox else { return }

        setInputLetterbox(newLetterbox)
        let config = makeStreamConfiguration(
            mode: mode, frameRate: currentFrameRate, codec: currentCodec,
            includeAudio: activeAudioSender != nil, letterbox: newLetterbox, isHDR: currentIsHDR)

        do {
            try await stream.updateConfiguration(config)
            requestKeyframe()
            NearaLog.display.info(
                "Updated mirror letterbox for display \(bundle.displayID, privacy: .public) (\(Int(displaySize.width), privacy: .public)x\(Int(displaySize.height), privacy: .public))"
            )
        } catch {
            NearaLog.display.error(
                "Failed to update mirror letterbox: \(String(describing: error), privacy: .public)")
        }
    }

    func performStartCapture(
        mode: DisplayMode, frameRate: FrameRatePreference, includeAudio: Bool,
        bitratePreference: BitratePreference, hostCeiling: Int,
        codecCandidates: [VideoCodec] = VideoCodec.preferredOrder, wantsHDR: Bool = false
    ) async throws {
        guard !isEnded, scope.isActive, let displayBundle else {
            throw HostSessionError.invalidState
        }

        let abrController = BitratePolicy.controller(for: bitratePreference, ceiling: hostCeiling)
        let fixedBitRate = BitratePolicy.fixedRate(for: bitratePreference, ceiling: hostCeiling)

        let sender = SessionVideoSender(
            scope: scope, grant: grant, bitrateController: abrController,
            fixedBitRate: fixedBitRate, sendSessionData: sendSessionData
        ) { [weak self] reason in
            Task { @MainActor [weak self] in
                guard let self, !self.isEnded, self.scope.isActive else { return }

                NearaLog.video.error("Video stream failed: \(reason, privacy: .public)")

                self.onFatalError(reason)
            }
        }

        var audioSender: SessionAudioSender?

        if includeAudio {
            let createdAudioSender = SessionAudioSender(
                scope: scope, grant: grant, sendSessionData: sendSessionData
            ) { [weak self] reason in
                Task { @MainActor [weak self] in
                    guard let self else { return }

                    NearaLog.video.error("Audio stream failed: \(reason, privacy: .public)")

                    self.performStopAudio()
                }
            }

            audioSender = createdAudioSender
        }

        let operationID = UUID()
        captureOperationID = operationID
        activeVideoSender = sender
        activeAudioSender = audioSender

        let displayID = displayBundle.displayID
        let source = displayBundle.source

        let task = Task<Error?, Never> { @MainActor in
            var startedStream: SCStream?
            var newOutput: DisplayCaptureOutput?
            var newAudioOutput: AudioCaptureOutput?
            var newTimebase: CaptureTimebase?

            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: false)

                try Task.checkCancellation()

                guard captureOperationID == operationID, !isEnded else { throw CancellationError() }

                guard
                    let targetDisplay = content.displays.first(where: { $0.displayID == displayID })
                else { throw LocalCaptureError.displayNotFound }

                let filter = SCContentFilter(display: targetDisplay, excludingWindows: [])

                let rotation = DisplayRotation(degrees: CGDisplayRotation(displayID))
                setInputDisplayRotation(rotation)
                if rotation != .degrees0 {
                    NearaLog.display.info(
                        "Display \(displayID, privacy: .public) rotated \(rotation.rawValue, privacy: .public) deg; pre-rotating HID touch"
                    )
                }

                let timebase: CaptureTimebase
                let createdNewTimebase: Bool
                if let existing = activeCaptureTimebase {
                    timebase = existing
                    createdNewTimebase = false
                } else {
                    timebase = CaptureTimebase()
                    createdNewTimebase = true
                }

                try scope.checkActive()

                if createdNewTimebase {
                    newTimebase = timebase
                    activeCaptureTimebase = timebase
                    latencyProbeReplySequence = 0
                }

                let codecsToTry =
                    codecCandidates.isEmpty ? VideoCodec.preferredOrder : codecCandidates
                let displayHDR = Self.displaySupportsHDR(displayID)
                var createdOutput: DisplayCaptureOutput?
                var lastEncoderError: Error?

                for candidateCodec in codecsToTry {
                    let size = Self.captureDimensions(for: mode, codec: candidateCodec)
                    let candidateHDR = wantsHDR && displayHDR && candidateCodec.supportsHDR
                    do {
                        createdOutput = try DisplayCaptureOutput(
                            scope: scope, width: size.width, height: size.height,
                            frameRate: frameRate.keyframeInterval, codec: candidateCodec,
                            isHDR: candidateHDR, timebase: timebase,
                            shouldEncodeFrame: { sender.shouldEncodeFrame() },
                            nextEncodeRequest: { sender.nextEncodeRequest() },
                            onEncodedMessage: { message, token in
                                sender.send(message, longTermReferenceToken: token)
                            })
                        break
                    } catch {
                        lastEncoderError = error
                        NearaLog.video.warning(
                            "Encoder init failed for \(candidateCodec.displayName, privacy: .public): \(String(describing: error), privacy: .public) - stepping down"
                        )
                    }
                }

                guard let output = createdOutput else {
                    throw lastEncoderError ?? VideoEncoderError.invalidConfiguration
                }

                let captureSize = Self.captureDimensions(for: mode, codec: output.codec)
                let letterbox: CanvasLetterbox?
                if source == .mirror {
                    // The Mac's screen is fitted into the iPad's shape with bars.
                    let canvas = CGSize(width: captureSize.width, height: captureSize.height)
                    letterbox = CanvasLetterbox(
                        display: CGSize(width: targetDisplay.width, height: targetDisplay.height),
                        canvas: canvas)
                } else {
                    letterbox = nil
                }
                setInputLetterbox(letterbox)

                let configuration = makeStreamConfiguration(
                    mode: mode, frameRate: frameRate, codec: output.codec,
                    includeAudio: audioSender != nil, letterbox: letterbox, isHDR: output.isHDR)

                sender.setSupportsLongTermReferences(output.supportsLongTermReferences)

                sender.setBitrateHandler { [weak output] bitRate in
                    output?.setTargetBitRate(bitRate)
                }

                output.setPaused(isVideoPaused)
                newOutput = output

                let streamDelegate = CaptureStreamDelegate {
                    [weak hostSession = self] stream, reason in
                    Task { @MainActor [weak hostSession] in
                        await hostSession?.captureDidStop(stream, reason: reason)
                    }
                }
                let stream = SCStream(
                    filter: filter, configuration: configuration, delegate: streamDelegate)

                try stream.addStreamOutput(
                    output, type: .screen,
                    sampleHandlerQueue: DispatchQueue(
                        label: "dev.neara.capture", qos: .userInteractive))

                if let audioSender {
                    do {
                        try scope.checkActive()

                        let createdAudioOutput = AudioCaptureOutput(
                            scope: scope, timebase: timebase,
                            onEncodedMessage: { message in audioSender.send(message) },
                            onFailure: { [weak hostSession = self] reason in
                                Task { @MainActor [weak hostSession] in
                                    guard let hostSession else { return }

                                    NearaLog.video.error(
                                        "Audio capture failed: \(reason, privacy: .public)")

                                    hostSession.stopRemoteAudio(matching: audioSender)
                                }
                            })

                        try stream.addStreamOutput(
                            createdAudioOutput, type: .audio,
                            sampleHandlerQueue: DispatchQueue(
                                label: "dev.neara.audio", qos: .userInitiated))

                        newAudioOutput = createdAudioOutput
                    } catch {
                        NearaLog.video.error(
                            "Failed to attach audio output: \(String(describing: error), privacy: .public)"
                        )

                        audioSender.close()

                        if activeAudioSender === audioSender { activeAudioSender = nil }

                        newAudioOutput?.shutdown()
                        newAudioOutput = nil
                    }
                }

                startedStream = stream

                try await stream.startCapture()

                try Task.checkCancellation()
                try scope.checkActive()

                guard captureOperationID == operationID, !isEnded else { throw CancellationError() }

                captureOutput = output
                currentCodec = output.codec
                currentIsHDR = output.isHDR
                audioCaptureOutput = newAudioOutput
                captureStream = stream
                captureStreamDelegate = streamDelegate
                activePlan.audio = (newAudioOutput != nil)

                captureTask = nil

                NearaLog.video.info(
                    "Capture started (codec=\(output.codec.displayName, privacy: .public) hdr=\(output.isHDR, privacy: .public))"
                )
                return nil

            } catch {
                if let startedStream { try? await startedStream.stopCapture() }

                sender.close()
                audioSender?.close()

                if activeVideoSender === sender { activeVideoSender = nil }

                if let audioSender, activeAudioSender === audioSender { activeAudioSender = nil }

                if let newTimebase, activeCaptureTimebase === newTimebase {
                    activeCaptureTimebase = nil
                }

                newOutput?.shutdown()
                newAudioOutput?.shutdown()

                if captureOperationID == operationID {
                    captureOperationID = nil
                    captureTask = nil
                }

                NearaLog.video.error(
                    "Capture startup ended: \(String(describing: error), privacy: .public)")
                return error
            }
        }

        captureTask = task

        if let error = await task.value { throw error }
    }

    func stopScreenCaptureAndWait(preserveTimebase: Bool = false) async {
        activeVideoSender?.close()
        activeVideoSender = nil

        activeAudioSender?.close()
        activeAudioSender = nil

        if !preserveTimebase { activeCaptureTimebase = nil }

        let startup = captureTask

        startup?.cancel()

        if let startup { _ = await startup.value }

        let stream = captureStream
        let output = captureOutput
        let audioOutput = audioCaptureOutput

        captureStream = nil
        captureStreamDelegate = nil
        captureOutput = nil
        audioCaptureOutput = nil
        captureTask = nil

        if let stream {
            do { try await stream.stopCapture() } catch {
                NearaLog.video.error(
                    "Capture stop failed: \(String(describing: error), privacy: .public)")
            }
        }

        output?.shutdown()
        audioOutput?.shutdown()

        captureOperationID = nil

        if stream != nil || output != nil { NearaLog.video.info("Capture stopped") }
    }
}
