//
//  SessionAudioPipeline.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import AVFoundation
import Foundation
import os

@MainActor final class SessionAudioPipeline {
    // MARK: - Private Properties

    private static let outputSampleRate: Double = 48_000
    private static let minimumStartupPackets = 3
    private static let maximumBufferedSeconds: TimeInterval = 0.250
    private static let drainResumeThresholdSeconds: TimeInterval = 0.100
    private static let opusMaximumBufferedSeconds: TimeInterval = 0.220
    private static let opusDrainResumeThresholdSeconds: TimeInterval = 0.060
    private static let maximumPLCFramesPerGap = 3
    private static var audioSessionTask: Task<Void, Never>?
    private static var activeSessionOwner: ObjectIdentifier?

    private var stopped = false
    private var audioSessionActivated = false

    private var inputFormat: AVAudioFormat?
    private var outputFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var opusDecoder: OpusAudioDecoder?
    private var lastOpusSequenceNumber: UInt32?
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?

    private var scheduledFrames: Int64 = 0
    private var scheduledPacketCount = 0
    private var playerStarted = false
    private var isDrainingForLatency = false
    private var playbackGeneration: UInt64 = 0
    private var pendingConfiguration: Data?

    // MARK: - Private Methods

    private func deactivateAudioSession() {
        let owner = ObjectIdentifier(self)
        let wasOwner = Self.activeSessionOwner == owner
        let wasActivated = audioSessionActivated
        audioSessionActivated = false

        guard wasActivated || wasOwner else { return }

        if wasOwner { Self.activeSessionOwner = nil }

        let previous = Self.audioSessionTask
        Self.audioSessionTask = Task { @MainActor in
            await previous?.value

            // Skip deactivation if a newer pipeline (or a resumed self) claimed ownership.
            guard Self.activeSessionOwner == nil else { return }

            do {
                _ = try await AVAudioSession.sharedInstance().deactivate(
                    options: .notifyOthersOnDeactivation)
            } catch {
                NearaLog.audio.error(
                    "Session deactivation failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func teardownPlayback() {
        playbackGeneration &+= 1

        playerNode?.stop()
        engine?.stop()

        playerNode = nil
        engine = nil
        converter = nil
        opusDecoder = nil
        lastOpusSequenceNumber = nil
        inputFormat = nil
        outputFormat = nil

        scheduledFrames = 0
        scheduledPacketCount = 0
        playerStarted = false
        isDrainingForLatency = false
    }

    private func configure(with payload: Data) -> Bool {
        guard let config = AudioConfiguration.deserialize(payload) else {
            NearaLog.audio.error("Invalid audio configuration")
            close()
            return false
        }

        teardownPlayback()

        guard
            let pcmFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Self.outputSampleRate, channels: 2,
                interleaved: false)
        else {
            NearaLog.audio.error("Failed to build PCM format")
            close()
            return false
        }

        let newOpusDecoder: OpusAudioDecoder?
        let newAACFormat: AVAudioFormat?
        let newConverter: AVAudioConverter?

        if config.isOpus {
            do {
                newOpusDecoder = try OpusAudioDecoder(
                    sampleRate: Int32(config.sampleRate), channelCount: Int32(config.channelCount))
            } catch {
                NearaLog.audio.error(
                    "Failed to create Opus decoder: \(String(describing: error), privacy: .public)")
                close()
                return false
            }
            newAACFormat = nil
            newConverter = nil
        } else {
            var inputASBD = AudioStreamBasicDescription(
                mSampleRate: Float64(config.sampleRate), mFormatID: kAudioFormatMPEG4AAC,
                mFormatFlags: UInt32(MPEG4ObjectID.AAC_LC.rawValue), mBytesPerPacket: 0,
                mFramesPerPacket: 1024, mBytesPerFrame: 0,
                mChannelsPerFrame: UInt32(config.channelCount), mBitsPerChannel: 0, mReserved: 0)

            guard let aacFormat = AVAudioFormat(streamDescription: &inputASBD) else {
                NearaLog.audio.error("Failed to build AAC format")
                close()
                return false
            }

            guard let aacConverter = AVAudioConverter(from: aacFormat, to: pcmFormat) else {
                NearaLog.audio.error("Failed to create decoder")
                close()
                return false
            }

            aacConverter.magicCookie = config.magicCookie
            newOpusDecoder = nil
            newAACFormat = aacFormat
            newConverter = aacConverter
        }

        do {
            try SessionAudioRoute.apply()
        } catch {
            NearaLog.audio.error(
                "Playback setup failed: \(String(describing: error), privacy: .public)")
            close()
            return false
        }

        let generation = playbackGeneration

        activateAudioSessionAndRun(generation: generation, failureLabel: "Playback setup failed") {
            let newEngine = AVAudioEngine()
            let newPlayerNode = AVAudioPlayerNode()

            newEngine.attach(newPlayerNode)
            try newEngine.connectNode(newPlayerNode, to: newEngine.mainMixerNode, format: pcmFormat)

            try newEngine.start()

            self.inputFormat = newAACFormat
            self.outputFormat = pcmFormat
            self.converter = newConverter
            self.opusDecoder = newOpusDecoder
            self.lastOpusSequenceNumber = nil
            self.engine = newEngine
            self.playerNode = newPlayerNode

            let codecLabel = config.isOpus ? "Opus" : "AAC-LC"
            NearaLog.audio.info(
                "Configured \(codecLabel, privacy: .public) decoder: \(config.sampleRate, privacy: .public)Hz \(config.channelCount, privacy: .public)ch cookie=\(config.magicCookie.count, privacy: .public)B"
            )
        }

        return true
    }

    private func activateAudioSessionAndRun(
        generation: UInt64, failureLabel: String, action: @escaping @MainActor () throws -> Void
    ) {
        let owner = ObjectIdentifier(self)
        Self.activeSessionOwner = owner

        let previous = Self.audioSessionTask
        Self.audioSessionTask = Task { @MainActor [weak self] in
            await previous?.value

            guard let self, !self.stopped, !self.isSuspended,
                self.playbackGeneration == generation,
                Self.activeSessionOwner == owner
            else { return }

            do {
                _ = try await AVAudioSession.sharedInstance().activate(options: [])

                guard !self.stopped, !self.isSuspended,
                    self.playbackGeneration == generation,
                    Self.activeSessionOwner == owner
                else {
                    if Self.activeSessionOwner == owner {
                        Self.activeSessionOwner = nil
                        _ = try? await AVAudioSession.sharedInstance().deactivate(
                            options: .notifyOthersOnDeactivation)
                    }
                    return
                }

                self.audioSessionActivated = true
                try action()
            } catch {
                guard !self.stopped, !self.isSuspended,
                    self.playbackGeneration == generation
                else { return }

                NearaLog.audio.error(
                    "\(failureLabel, privacy: .public): \(String(describing: error), privacy: .public)"
                )
                self.close()
            }
        }
    }

    private func makePCMBuffer(
        fromInterleaved samples: [Float], frameCount: Int, channelCount: Int,
        outputFormat: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        guard frameCount > 0,
            let pcmBuffer = AVAudioPCMBuffer(
                pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(frameCount)),
            let channelData = pcmBuffer.floatChannelData
        else { return nil }

        pcmBuffer.frameLength = AVAudioFrameCount(frameCount)
        let left = channelData[0]
        let right = channelData[1]

        if channelCount >= 2 {
            for frame in 0..<frameCount {
                let base = frame * channelCount
                left[frame] = samples[base]
                right[frame] = samples[base + 1]
            }
        } else {
            for frame in 0..<frameCount {
                let sample = samples[frame]
                left[frame] = sample
                right[frame] = sample
            }
        }

        return pcmBuffer
    }

    private func scheduleDecodedBuffer(
        _ pcmBuffer: AVAudioPCMBuffer, engine: AVAudioEngine, playerNode: AVAudioPlayerNode
    ) -> Bool {
        guard pcmBuffer.frameLength > 0 else { return true }

        let frameCount = Int64(pcmBuffer.frameLength)
        let currentGeneration = playbackGeneration

        scheduledFrames += frameCount
        scheduledPacketCount += 1

        playerNode.scheduleBuffer(pcmBuffer, completionCallbackType: .dataPlayedBack) {
            [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped, self.playbackGeneration == currentGeneration else {
                    return
                }

                self.scheduledFrames = max(0, self.scheduledFrames - frameCount)
            }
        }

        if !playerStarted && scheduledPacketCount >= Self.minimumStartupPackets {
            if !engine.isRunning {
                do { try engine.start() } catch {
                    NearaLog.audio.error(
                        "Engine start failed: \(String(describing: error), privacy: .public)")

                    close()
                    return false
                }
            }

            do { try playerNode.playAudio() } catch {
                NearaLog.audio.error(
                    "Player start failed: \(String(describing: error), privacy: .public)")

                close()
                return false
            }

            playerStarted = true

            NearaLog.audio.info("Playback started")
        }

        return true
    }

    private func decodeAndSchedule(_ message: StreamMessage) -> Bool {
        guard audioSessionActivated, let outputFormat, let engine, let playerNode else {
            // Ignore audio frames arriving before configuration.
            return true
        }

        let isOpus = opusDecoder != nil
        guard isOpus || (converter != nil && inputFormat != nil) else { return true }

        lastAudioTimestamp = message.timestamp

        let maxBuffer = isOpus ? Self.opusMaximumBufferedSeconds : Self.maximumBufferedSeconds
        let resumeThreshold =
            isOpus ? Self.opusDrainResumeThresholdSeconds : Self.drainResumeThresholdSeconds
        let scheduledSeconds = Double(scheduledFrames) / Self.outputSampleRate

        if isDrainingForLatency {
            if scheduledSeconds < resumeThreshold {
                isDrainingForLatency = false
            } else {
                if isOpus { lastOpusSequenceNumber = message.sequenceNumber }
                return true
            }
        } else if scheduledSeconds > maxBuffer {
            isDrainingForLatency = true

            NearaLog.audio.warning(
                "Buffer exceeded \(Int(maxBuffer * 1000), privacy: .public)ms; draining")

            if isOpus { lastOpusSequenceNumber = message.sequenceNumber }
            return true
        }

        let payload = message.payload

        guard !payload.isEmpty else { return true }

        if let opusDecoder {
            // Drop stale out-of-order datagrams; conceal short forward gaps with Opus PLC.
            if let lastSeq = lastOpusSequenceNumber {
                let delta = Int32(bitPattern: message.sequenceNumber &- lastSeq)
                if delta <= 0 { return true }

                let missingCount = min(Int(delta - 1), Self.maximumPLCFramesPerGap)
                for _ in 0..<missingCount {
                    if let plc = try? opusDecoder.decodePLC(),
                        let plcBuffer = makePCMBuffer(
                            fromInterleaved: plc.samples, frameCount: plc.frameCount,
                            channelCount: Int(opusDecoder.channelCount), outputFormat: outputFormat)
                    {
                        if !scheduleDecodedBuffer(plcBuffer, engine: engine, playerNode: playerNode)
                        {
                            return false
                        }
                    }
                }
            }
            lastOpusSequenceNumber = message.sequenceNumber

            do {
                let decoded = try opusDecoder.decode(payload)
                guard
                    let pcmBuffer = makePCMBuffer(
                        fromInterleaved: decoded.samples, frameCount: decoded.frameCount,
                        channelCount: Int(opusDecoder.channelCount), outputFormat: outputFormat)
                else { return true }

                return scheduleDecodedBuffer(pcmBuffer, engine: engine, playerNode: playerNode)
            } catch {
                NearaLog.audio.error(
                    "Opus decode failed: \(String(describing: error), privacy: .public)")
                return true
            }
        }

        guard let converter, let inputFormat else { return true }

        let compressedBuffer = AVAudioCompressedBuffer(
            format: inputFormat, packetCapacity: 1, maximumPacketSize: payload.count)

        payload.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }

            compressedBuffer.data.copyMemory(from: baseAddress, byteCount: payload.count)
        }

        compressedBuffer.byteLength = UInt32(payload.count)
        compressedBuffer.packetCount = 1

        if let descriptions = compressedBuffer.packetDescriptions {
            descriptions[0] = AudioStreamPacketDescription(
                mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(payload.count))
        }

        let ratio = outputFormat.sampleRate / inputFormat.sampleRate

        let frameCapacity = AVAudioFrameCount(ceil(1024.0 * ratio)) + 64

        guard
            let pcmBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: frameCapacity)
        else {
            NearaLog.audio.error("Failed to allocate PCM buffer")
            close()
            return false
        }

        var inputConsumed = false
        var convertError: NSError?

        let status = converter.convert(to: pcmBuffer, error: &convertError) { _, outStatus in
            if inputConsumed {
                outStatus.pointee = .noDataNow
                return nil
            }

            inputConsumed = true
            outStatus.pointee = .haveData
            return compressedBuffer
        }

        if status == .error || convertError != nil {
            NearaLog.audio.error(
                "Decode failed: \(String(describing: convertError), privacy: .public)")

            close()
            return false
        }

        return scheduleDecodedBuffer(pcmBuffer, engine: engine, playerNode: playerNode)
    }

    // MARK: - Properties

    let scope: SessionWorkScope

    private(set) var lastAudioTimestamp: UInt64 = 0
    /// True while the app is in the background.
    private(set) var isSuspended = false

    var context: SessionContext { scope.context }
    var isActive: Bool { !stopped && scope.isActive }
    var bufferedMs: Double { (Double(scheduledFrames) / Self.outputSampleRate) * 1000.0 }

    // MARK: - Initialization

    init(scope: SessionWorkScope) { self.scope = scope }

    // MARK: - Methods

    @discardableResult func receive(_ message: StreamMessage) -> Bool {
        guard isActive else { return false }

        if isSuspended {
            // Keep the newest configuration for resume();
            // the audio session cannot start in background.
            if message.type == .audioConfiguration { pendingConfiguration = message.payload }

            return true
        }

        switch message.type {
        case .audioConfiguration: return configure(with: message.payload)

        case .audioFrame: return decodeAndSchedule(message)

        default: return false
        }
    }

    /// Stops playback and releases the audio session while
    /// keeping the decoder configuration, so playback can
    /// resume without the host resending audioConfiguration.
    /// Frames are dropped until resume().
    func suspend() {
        guard !stopped, !isSuspended else { return }

        isSuspended = true

        playbackGeneration &+= 1
        playerNode?.stop()
        engine?.stop()
        scheduledFrames = 0
        scheduledPacketCount = 0
        playerStarted = false
        isDrainingForLatency = false

        deactivateAudioSession()

        NearaLog.audio.info("Playback suspended")
    }

    /// Reactivates the audio session and engine. Playback
    /// restarts after the usual startup buffering.
    func resume() {
        guard !stopped, isSuspended else { return }

        isSuspended = false

        if let pending = pendingConfiguration {
            pendingConfiguration = nil
            _ = configure(with: pending)
            return
        }

        guard engine != nil else {
            // Not configured yet; configure() sets up.
            return
        }

        let generation = playbackGeneration

        activateAudioSessionAndRun(generation: generation, failureLabel: "Resume failed") {
            guard let engine = self.engine else { return }

            try engine.start()
            NearaLog.audio.info("Playback resumed")
        }
    }

    func close() {
        guard !stopped else { return }

        stopped = true
        pendingConfiguration = nil

        teardownPlayback()
        deactivateAudioSession()
    }
}
