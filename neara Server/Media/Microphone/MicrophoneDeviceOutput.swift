//
//  MicrophoneDeviceOutput.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import AVFoundation
import CoreAudio
import Foundation
import os

/// Where decoded microphone audio goes.
@MainActor protocol MicrophoneSink: AnyObject {
    /// Mono Float32 at 48 kHz.
    func push(_ samples: [Float])

    /// The stream ended; release the audio device.
    func stop()
}

/// Plays the iPad's microphone into the driver's hidden feed device. The
/// driver loops it back out of the "neara Microphone" input, so what is
/// played here is what applications recording from it hear.
@MainActor final class MicrophoneDeviceOutput: MicrophoneSink {
    // MARK: - Private Properties

    private static let sampleRate = 48_000.0

    /// Audio already queued for the device beyond this is dropped, which keeps
    /// the delay bounded when the iPad's clock runs faster than this Mac's.
    private static let maximumQueuedFrames = 48 * 80

    private static let retryInterval: Duration = .seconds(2)

    private let clock = ContinuousClock()

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var format: AVAudioFormat?
    private var queuedFrames = 0
    private var nextStartAttempt: ContinuousClock.Instant?
    private var configurationObserver: NSObjectProtocol?
    /// Bumped whenever the player is reset, so completions of buffers scheduled
    /// before the reset do not corrupt the queued-frame count.
    private var playerGeneration = 0

    // MARK: - Lifecycle

    isolated deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    // MARK: - Private Methods

    private static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var uid = uid as CFString

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

        var size = UInt32(MemoryLayout<AudioDeviceID>.size)

        let status = withUnsafeMutablePointer(to: &uid) { uidPointer in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), uidPointer, &size, &deviceID)
        }

        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }

        return deviceID
    }

    /// Points the engine's output at the virtual device. The engine falls back to
    /// the system default output whenever it reconfigures, so this runs on every start.
    private static func select(_ deviceID: AudioDeviceID, on engine: AVAudioEngine) -> OSStatus {
        var deviceID = deviceID

        return engine.outputNode.withAudioUnit { unit -> OSStatus in
            guard let unit else { return kAudioUnitErr_Uninitialized }

            return AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
    }

    /// Returns false while the virtual device is missing (driver not installed
    /// yet) or the engine cannot start; callers retry later.
    private func startIfNeeded() -> Bool {
        if engine != nil { return true }

        if let nextStartAttempt, clock.now < nextStartAttempt { return false }

        nextStartAttempt = clock.now + Self.retryInterval

        guard let deviceID = Self.deviceID(forUID: MicrophoneDriverProtocol.feedDeviceUID),
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1,
                interleaved: false)
        else {
            NearaLog.audio.warning("Microphone device not found; is the driver installed?")
            return false
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()

        let status = Self.select(deviceID, on: engine)

        guard status == noErr else {
            NearaLog.audio.error("Could not select microphone device: \(status, privacy: .public)")
            return false
        }

        engine.attach(player)

        do {
            try engine.connectNode(player, to: engine.mainMixerNode, format: format)
            try engine.start()
        } catch {
            NearaLog.audio.error(
                "Microphone output failed: \(String(describing: error), privacy: .public)")
            return false
        }

        do { try player.playAudio() } catch {
            NearaLog.audio.error(
                "Microphone player failed: \(String(describing: error), privacy: .public)")
            engine.stop()
            return false
        }

        self.engine = engine
        self.player = player
        self.format = format
        queuedFrames = 0

        // Selecting the virtual device makes the engine's I/O unit reconfigure
        // right after it starts, and the engine stops itself when that happens.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.restartAfterConfigurationChange() } }

        NearaLog.audio.info("Microphone output started")

        return true
    }

    /// Restarts a stopped engine in place. If that fails the output is torn down
    /// so the next pushed frames rebuild it after the retry interval.
    private func restartAfterConfigurationChange() {
        guard let engine, let player, !engine.isRunning else { return }

        do {
            guard let deviceID = Self.deviceID(forUID: MicrophoneDriverProtocol.feedDeviceUID),
                Self.select(deviceID, on: engine) == noErr
            else { throw CocoaError(.fileNoSuchFile) }

            // Buffers queued before the stop are discarded with the player's state.
            player.stop()
            playerGeneration += 1
            queuedFrames = 0

            try engine.start()
            try player.playAudio()

            NearaLog.audio.info("Microphone output restarted after configuration change")
        } catch {
            NearaLog.audio.error(
                "Microphone output restart failed: \(String(describing: error), privacy: .public)")
            stop()
        }
    }

    // MARK: - Methods

    func push(_ samples: [Float]) {
        guard !samples.isEmpty, startIfNeeded(), let player, let format else { return }

        guard queuedFrames + samples.count <= Self.maximumQueuedFrames,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else { return }

        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)

        let frames = samples.count
        queuedFrames += frames

        let generation = playerGeneration

        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.playerGeneration == generation else { return }

                self.queuedFrames -= frames
            }
        }
    }

    func stop() {
        if engine != nil { NearaLog.audio.info("Microphone output stopped") }

        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil

        player?.stop()
        engine?.stop()

        playerGeneration &+= 1
        player = nil
        engine = nil
        format = nil
        queuedFrames = 0
        nextStartAttempt = nil
    }
}
