//
//  VideoReceiver.swift
//  neara
//
//  Created by Helloyunho on 11/29/26.
//

import CoreMedia
import CoreVideo
import Foundation
import os

nonisolated final class VideoReceiver: @unchecked Sendable {
    // MARK: - Private Properties

    private let reconstructor = VideoReconstructor()
    private let decoder = VideoDecoder()
    private let renderer: DisplayRenderer
    private let receiveLock = NSLock()
    private let recoverySignal = VideoRecoverySignal()
    private let onRecoveryNeeded: () -> Void

    private var stopped = false
    private var configured = false
    private var awaitingKeyframe = true

    private var nalLengthSize: Int?
    private var activeCodec: VideoCodec?

    /// Guards the feedback state below. Separate from `receiveLock`
    /// because decode completions arrive on the decoder's thread while
    /// `receive` may be waiting on the decoder.
    private let feedbackLock = NSLock()
    private var delayEstimator = QueuingDelayEstimator()
    /// Bumped whenever the decoding chain breaks or restarts, so late
    /// completions from an older chain are ignored.
    private var chainGeneration: UInt64 = 0
    private var chainStart: UInt32?
    private var lastDecoded: UInt32?

    // MARK: - Private Methods

    private static func monotonicMicros() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000
    }

    private func requireRecovery() {
        awaitingKeyframe = true
        breakChain()

        if recoverySignal.signal() { onRecoveryNeeded() }
    }

    private func breakChain() {
        feedbackLock.lock()
        breakChainLocked()
        feedbackLock.unlock()
    }

    private func breakChainLocked() {
        chainGeneration &+= 1
        chainStart = nil
        lastDecoded = nil
    }

    /// Starts a new chain at `sequence`; returns its generation.
    private func startChain(at sequence: UInt32) -> UInt64 {
        feedbackLock.lock()
        defer { feedbackLock.unlock() }

        chainGeneration &+= 1
        chainStart = sequence
        lastDecoded = nil
        return chainGeneration
    }

    private func currentChainGeneration() -> UInt64? {
        feedbackLock.lock()
        defer { feedbackLock.unlock() }

        return chainStart == nil ? nil : chainGeneration
    }

    private func decodeFinished(sequence: UInt32, generation: UInt64, succeeded: Bool) {
        feedbackLock.lock()
        defer { feedbackLock.unlock() }

        guard generation == chainGeneration, chainStart != nil else { return }

        if succeeded {
            lastDecoded = sequence
        } else {
            // Frames after a failed one can't be trusted as references.
            breakChainLocked()
        }
    }

    // MARK: - Initialization

    init(renderer: DisplayRenderer, onRecoveryNeeded: @escaping () -> Void = {}) {
        self.renderer = renderer
        self.onRecoveryNeeded = onRecoveryNeeded

        decoder.onDecodedFrameWithTimestamp = { [weak renderer] pixelBuffer, hostTimestamp in

            renderer?.updatePixelBuffer(pixelBuffer, hostTimestamp: hostTimestamp)
        }

        let signal = recoverySignal

        decoder.onDecodeFailure = { if signal.signal() { onRecoveryNeeded() } }
    }

    // MARK: - Methods

    /// The report for the Mac: delay seen since the last call, and the
    /// frames decoded in the current chain.
    func takeFeedback() -> VideoFeedback {
        feedbackLock.lock()
        defer { feedbackLock.unlock() }

        let delay = delayEstimator.takeIntervalMinimum()

        return VideoFeedback(
            queuingDelayMicros: UInt32(clamping: delay), chainStartSequence: chainStart ?? 0,
            lastDecodedSequence: lastDecoded ?? 0,
            hasDecodedChain: chainStart != nil && lastDecoded != nil)
    }

    /// The transport dropped frames before they reached us: decode
    /// nothing until the next keyframe and ask for one.
    func noteTransportDrop() {
        receiveLock.lock()
        defer { receiveLock.unlock() }

        guard !stopped else { return }

        requireRecovery()
    }

    func receive(_ data: Data) {
        guard let message = StreamMessage.deserialize(data) else {
            NearaLog.video.error("Invalid video message")
            return
        }

        receive(message)
    }

    func receive(_ message: StreamMessage) {
        receiveLock.lock()
        defer { receiveLock.unlock() }

        guard !stopped else { return }

        if recoverySignal.consume() {
            awaitingKeyframe = true
            breakChain()
        }

        switch message.type {
        case .videoConfiguration:
            configured = false
            awaitingKeyframe = true
            nalLengthSize = nil
            activeCodec = nil
            breakChain()

            guard let config = VideoConfiguration.deserialize(message.payload) else {
                NearaLog.video.error("Invalid video configuration")
                return
            }

            guard reconstructor.configure(config) else {
                NearaLog.video.error("Configuration failed")
                return
            }

            nalLengthSize = Int(config.nalLengthSize)
            activeCodec = config.codec

            configured = true

            NearaLog.video.info("Video configuration received")

        case .videoFrame:
            feedbackLock.lock()
            delayEstimator.add(
                captureMicros: message.timestamp, arrivalMicros: Self.monotonicMicros())
            feedbackLock.unlock()

            guard configured, let nalLengthSize, let activeCodec else { return }
            guard let units = parseNALUnits(message.payload, lengthSize: nalLengthSize) else {
                requireRecovery()
                return
            }

            let actualIDR = units.contains { $0.isKeyframe(codec: activeCodec) }
            let advertisedKeyframe = message.flags.contains(.keyframe)
            guard actualIDR == advertisedKeyframe else {
                requireRecovery()

                NearaLog.video.warning("Keyframe flag mismatch")

                return
            }

            let isRecoveryPoint = !actualIDR && message.flags.contains(.recoveryPoint)

            guard !awaitingKeyframe || actualIDR || isRecoveryPoint else { return }
            guard let sampleBuffer = reconstructor.reconstruct(message) else {
                requireRecovery()

                NearaLog.video.error("Frame reconstruction failed")

                return
            }

            if awaitingKeyframe && isRecoveryPoint {
                NearaLog.video.info("Resuming from recovery point without a keyframe")
            }

            let sequence = message.sequenceNumber
            let generation: UInt64?
            if actualIDR || (awaitingKeyframe && isRecoveryPoint) {
                generation = startChain(at: sequence)
            } else {
                generation = currentChainGeneration()
            }

            awaitingKeyframe = false
            decoder.decode(sampleBuffer, codec: activeCodec, hostTimestamp: message.timestamp) {
                [weak self] succeeded in
                guard let self, let generation else { return }
                self.decodeFinished(sequence: sequence, generation: generation, succeeded: succeeded)
            }

        default: break
        }
    }

    func shutdown() {
        receiveLock.lock()

        guard !stopped else {
            receiveLock.unlock()
            return
        }

        stopped = true
        recoverySignal.close()
        breakChain()
        configured = false
        awaitingKeyframe = true
        nalLengthSize = nil

        receiveLock.unlock()

        decoder.shutdown()

        renderer.clearFrame()
    }
}
