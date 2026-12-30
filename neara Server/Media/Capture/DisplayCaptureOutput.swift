//
//  DisplayCaptureOutput.swift
//  neara
//
//  Created by Helloyunho on 11/29/26.
//

import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

nonisolated final class CaptureTimebase: @unchecked Sendable {
    // MARK: - Private Properties

    private let lock = NSLock()

    private var initialPTS: CMTime?

    // MARK: - Methods

    func timestamp(for pts: CMTime) -> UInt64? {
        guard pts.isNumeric else { return nil }

        lock.lock()

        if initialPTS == nil { initialPTS = pts }
        let base = initialPTS

        lock.unlock()

        guard let base else { return nil }
        let relative = CMTimeSubtract(pts, base)
        let microseconds = CMTimeConvertScale(
            relative, timescale: 1_000_000, method: .roundHalfAwayFromZero)
        guard microseconds.isNumeric else { return nil }
        if microseconds.value < 0 { return 0 }

        return UInt64(exactly: microseconds.value)
    }

    func timestamp(from sampleBuffer: CMSampleBuffer) -> UInt64? {
        timestamp(for: sampleBuffer.presentationTimeStamp)
    }

    func now() -> UInt64? {
        lock.lock()
        let base = initialPTS
        lock.unlock()

        guard let base else { return nil }
        let current = CMClockGetTime(CMClockGetHostTimeClock())
        guard current.isNumeric else { return nil }
        let relative = CMTimeSubtract(current, base)
        let microseconds = CMTimeConvertScale(
            relative, timescale: 1_000_000, method: .roundHalfAwayFromZero)
        guard microseconds.isNumeric else { return nil }
        if microseconds.value < 0 { return 0 }

        return UInt64(exactly: microseconds.value)
    }
}

nonisolated final class DisplayCaptureOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    // MARK: - Private Properties

    private let encoder: VideoEncoder
    private let scope: SessionWorkScope
    private let timebase: CaptureTimebase

    private let shouldEncodeFrame: () -> Bool
    private let nextEncodeRequest: () -> VideoEncodeRequest

    private let onEncodedMessage: (StreamMessage, Int?) -> Void
    private let outputLock = NSLock()

    private var stopped = false
    private var paused = false
    private var configurationSent = false
    private var seqNumber: UInt32 = 0

    // MARK: - Private Methods

    private func handleEncodedFrame(_ frame: EncodedVideoFrame) {
        let sampleBuffer = frame.sampleBuffer

        guard scope.isActive, let format = sampleBuffer.formatDescription,
            let lengthSize = format.nalUnitHeaderLength,
            let payload = extractData(from: sampleBuffer),
            let units = parseNALUnits(payload, lengthSize: lengthSize)
        else { return }

        let isKeyframe = units.contains { $0.isKeyframe(codec: encoder.codec) }
        guard let timestamp = makeTimestamp(from: sampleBuffer) else { return }

        var messages: [(StreamMessage, Int?)] = []

        outputLock.lock()
        guard !stopped, scope.isActive else {
            outputLock.unlock()
            return
        }

        if !configurationSent || isKeyframe {
            guard isKeyframe else {
                outputLock.unlock()
                return
            }

            let config = VideoConfiguration(
                codec: encoder.codec, nalLengthSize: UInt8(lengthSize),
                parameterSets: Array(format.parameterSets))

            let configMessage = StreamMessage(
                type: .videoConfiguration, flags: [], sequenceNumber: seqNumber, timestamp: 0,
                payload: config.serialize())
            seqNumber &+= 1
            messages.append((configMessage, nil))
            configurationSent = true
        }

        var flags: MessageFlags = []
        if isKeyframe {
            flags.insert(.keyframe)
        } else if frame.isRecoveryPoint {
            flags.insert(.recoveryPoint)
        }

        let frameMessage = StreamMessage(
            type: .videoFrame, flags: flags, sequenceNumber: seqNumber, timestamp: timestamp,
            payload: payload)
        seqNumber &+= 1
        messages.append((frameMessage, frame.longTermReferenceToken))
        outputLock.unlock()

        for (message, token) in messages {
            guard scope.isActive else { return }
            onEncodedMessage(message, token)
        }
    }

    private func makeTimestamp(from sampleBuffer: CMSampleBuffer) -> UInt64? {
        timebase.timestamp(from: sampleBuffer)
    }

    // MARK: - Properties

    var codec: VideoCodec { encoder.codec }
    var isHDR: Bool { encoder.isHDR }

    var supportsLongTermReferences: Bool { encoder.supportsLongTermReferences }

    // MARK: - Initialization

    init(
        scope: SessionWorkScope, width: Int = 1920, height: Int = 1080, frameRate: Int = 30,
        codec: VideoCodec = .hevc, isHDR: Bool = false,
        timebase: CaptureTimebase = CaptureTimebase(),
        shouldEncodeFrame: @escaping () -> Bool = { true },
        nextEncodeRequest: @escaping () -> VideoEncodeRequest = { VideoEncodeRequest() },
        onEncodedMessage: @escaping (StreamMessage, Int?) -> Void
    ) throws {
        self.encoder = try VideoEncoder(
            width: width, height: height, frameRate: frameRate, codec: codec, isHDR: isHDR)
        self.scope = scope
        self.timebase = timebase
        self.shouldEncodeFrame = shouldEncodeFrame
        self.nextEncodeRequest = nextEncodeRequest
        self.onEncodedMessage = onEncodedMessage

        super.init()

        encoder.onEncodedFrame = { [weak self] frame in self?.handleEncodedFrame(frame) }
    }

    // MARK: - Methods

    func setTargetBitRate(_ bitsPerSecond: Int) { encoder.setTargetBitRate(bitsPerSecond) }

    func setPaused(_ paused: Bool) {
        outputLock.lock()
        self.paused = paused
        outputLock.unlock()
    }

    func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, sampleBuffer.isValid, sampleBuffer.imageBuffer != nil else { return }

        outputLock.lock()
        let acceptsFrame = !stopped && !paused
        outputLock.unlock()

        guard acceptsFrame, scope.isActive else { return }

        guard shouldEncodeFrame() else { return }

        encoder.encode(sampleBuffer, request: nextEncodeRequest())
    }

    func shutdown() {
        outputLock.lock()

        guard !stopped else {
            outputLock.unlock()
            return
        }

        stopped = true

        outputLock.unlock()

        encoder.shutdown()
    }
}
