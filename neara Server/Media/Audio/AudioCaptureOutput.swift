//
//  AudioCaptureOutput.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit
import os

nonisolated final class AudioCaptureOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    // MARK: - Private Types

    private enum AudioCaptureError: Error {
        case invalidOutputFormat
        case converterCreationFailed
        case conversionFailed(String)
    }

    // MARK: - Private Properties

    private static let outputSampleRate: UInt32 = 48_000
    private static let outputChannelCount: UInt8 = 2
    private static let framesPerPacket = OpusAudioEncoder.samplesPerFrame

    private let scope: SessionWorkScope
    private let timebase: CaptureTimebase
    private let onEncodedMessage: (StreamMessage) -> Void
    private let onFailure: (String) -> Void
    private let outputLock = NSLock()

    private var stopped = false
    private var configurationSent = false
    private var seqNumber: UInt32 = 0

    private var opusEncoder: OpusAudioEncoder?
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var canonicalPCMFormat: AVAudioFormat?
    private var interleaveScratch: [Float] = []

    // MARK: - Private Methods

    private static func isNative48kStereoFloat32(_ format: AVAudioFormat) -> Bool {
        format.commonFormat == .pcmFormatFloat32
            && Int(format.sampleRate.rounded()) == Int(outputSampleRate)
            && format.channelCount == AVAudioChannelCount(outputChannelCount)
    }

    // Caller holds outputLock.
    private func ensurePipeline(for sampleFormat: AVAudioFormat) throws -> (
        OpusAudioEncoder, AVAudioFormat, AVAudioConverter?
    ) {
        if let opusEncoder, let canonicalPCMFormat, inputFormat == sampleFormat {
            return (opusEncoder, canonicalPCMFormat, converter)
        }

        guard
            let targetPCM = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Double(Self.outputSampleRate),
                channels: AVAudioChannelCount(Self.outputChannelCount), interleaved: true)
        else { throw AudioCaptureError.invalidOutputFormat }

        let newConverter: AVAudioConverter?
        if Self.isNative48kStereoFloat32(sampleFormat) {
            // Fast path: 48 kHz 2ch Float32 (interleaved or planar) needs no AVAudioConverter.
            newConverter = nil
        } else {
            guard let created = AVAudioConverter(from: sampleFormat, to: targetPCM) else {
                throw AudioCaptureError.converterCreationFailed
            }
            newConverter = created
        }

        let newEncoder = try OpusAudioEncoder(
            sampleRate: Int32(Self.outputSampleRate), channelCount: Int32(Self.outputChannelCount),
            samplesPerFrame: Self.framesPerPacket)

        opusEncoder = newEncoder
        converter = newConverter
        inputFormat = sampleFormat
        canonicalPCMFormat = targetPCM
        configurationSent = false

        NearaLog.audio.info(
            "Encoder configured: \(Int(sampleFormat.sampleRate), privacy: .public)Hz \(sampleFormat.channelCount, privacy: .public)ch -> Opus \(Self.outputSampleRate, privacy: .public)Hz \(Self.outputChannelCount, privacy: .public)ch \(OpusAudioEncoder.frameDurationMs, privacy: .public)ms"
        )

        return (newEncoder, targetPCM, newConverter)
    }

    // Caller holds outputLock.
    private func encode(
        pcmBuffer: AVAudioPCMBuffer, samplePTS: CMTime, encoder: OpusAudioEncoder,
        targetFormat: AVAudioFormat, converter: AVAudioConverter?
    ) throws -> [StreamMessage] {
        let packets: [Data]

        if let converter {
            let ratio = targetFormat.sampleRate / pcmBuffer.format.sampleRate
            let outputCapacity = max(
                AVAudioFrameCount(ceil(Double(pcmBuffer.frameLength) * ratio)), 1)
            guard
                let converted = AVAudioPCMBuffer(
                    pcmFormat: targetFormat, frameCapacity: outputCapacity)
            else { throw AudioCaptureError.invalidOutputFormat }

            var inputProvided = false
            var convertError: NSError?

            let status = converter.convert(to: converted, error: &convertError) { _, outStatus in
                if inputProvided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                inputProvided = true
                outStatus.pointee = .haveData
                return pcmBuffer
            }

            if status == .error || convertError != nil {
                throw AudioCaptureError.conversionFailed(String(describing: convertError))
            }

            guard converted.frameLength > 0,
                let mData = converted.audioBufferList.pointee.mBuffers.mData
            else { return [] }

            let sampleCount = Int(converted.frameLength) * Int(Self.outputChannelCount)
            let floatPtr = mData.assumingMemoryBound(to: Float.self)
            packets = try encoder.encode(
                interleavedFloat32: UnsafeBufferPointer(start: floatPtr, count: sampleCount))
        } else if pcmBuffer.format.isInterleaved {
            guard pcmBuffer.frameLength > 0,
                let mData = pcmBuffer.audioBufferList.pointee.mBuffers.mData
            else { return [] }

            let sampleCount = Int(pcmBuffer.frameLength) * Int(Self.outputChannelCount)
            let floatPtr = mData.assumingMemoryBound(to: Float.self)
            packets = try encoder.encode(
                interleavedFloat32: UnsafeBufferPointer(start: floatPtr, count: sampleCount))
        } else {
            // Fast planar -> interleaved copy for native 48 kHz stereo Float32 from SCStream.
            let frameCount = Int(pcmBuffer.frameLength)
            guard frameCount > 0, let channelData = pcmBuffer.floatChannelData else { return [] }

            let totalFloats = frameCount * 2
            if interleaveScratch.count < totalFloats {
                interleaveScratch = [Float](repeating: 0, count: totalFloats)
            }

            let left = channelData[0]
            let right = channelData[1]
            for i in 0..<frameCount {
                interleaveScratch[i * 2] = left[i]
                interleaveScratch[i * 2 + 1] = right[i]
            }

            packets = try interleaveScratch.withUnsafeBufferPointer { buf in
                try encoder.encode(
                    interleavedFloat32: UnsafeBufferPointer(
                        start: buf.baseAddress, count: totalFloats))
            }
        }

        var messages: [StreamMessage] = []

        for (packetIndex, payload) in packets.enumerated() {
            if !configurationSent {
                let config = AudioConfiguration.opus(
                    sampleRate: Self.outputSampleRate, channelCount: Self.outputChannelCount)

                let configMessage = StreamMessage(
                    type: .audioConfiguration, flags: [], sequenceNumber: seqNumber, timestamp: 0,
                    payload: config.serialize())

                seqNumber &+= 1
                configurationSent = true
                messages.append(configMessage)
            }

            let packetOffset = CMTime(
                value: CMTimeValue(packetIndex) * CMTimeValue(Self.framesPerPacket),
                timescale: CMTimeScale(Self.outputSampleRate))

            let packetPTS = CMTimeAdd(samplePTS, packetOffset)

            if let timestamp = timebase.timestamp(for: packetPTS) {
                let frameMessage = StreamMessage(
                    type: .audioFrame, flags: [], sequenceNumber: seqNumber, timestamp: timestamp,
                    payload: payload)

                seqNumber &+= 1
                messages.append(frameMessage)
            }
        }

        return messages
    }

    // MARK: - Initialization

    init(
        scope: SessionWorkScope, timebase: CaptureTimebase,
        onEncodedMessage: @escaping (StreamMessage) -> Void, onFailure: @escaping (String) -> Void
    ) {
        self.scope = scope
        self.timebase = timebase
        self.onEncodedMessage = onEncodedMessage
        self.onFailure = onFailure

        super.init()
    }

    // MARK: - Methods

    func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .audio, sampleBuffer.isValid, CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }

        guard let formatDescription = sampleBuffer.formatDescription,
            let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription),
            let sampleFormat = AVAudioFormat(streamDescription: asbdPointer)
        else { return }

        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)

        guard frameCount > 0,
            let pcmBuffer = AVAudioPCMBuffer(
                pcmFormat: sampleFormat, frameCapacity: AVAudioFrameCount(frameCount))
        else { return }

        pcmBuffer.frameLength = AVAudioFrameCount(frameCount)

        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frameCount),
            into: pcmBuffer.mutableAudioBufferList)

        guard copyStatus == noErr else {
            NearaLog.audio.error("Failed to copy PCM data: \(copyStatus, privacy: .public)")
            return
        }

        let samplePTS = sampleBuffer.presentationTimeStamp

        var outgoingMessages: [StreamMessage] = []
        var failureReason: String?

        outputLock.lock()

        if !stopped && scope.isActive {
            do {
                let (activeEncoder, targetPCM, activeConverter) = try ensurePipeline(
                    for: sampleFormat)

                outgoingMessages = try encode(
                    pcmBuffer: pcmBuffer, samplePTS: samplePTS, encoder: activeEncoder,
                    targetFormat: targetPCM, converter: activeConverter)
            } catch {
                stopped = true
                opusEncoder = nil
                converter = nil
                inputFormat = nil
                canonicalPCMFormat = nil
                configurationSent = false
                failureReason = String(describing: error)
            }
        }

        outputLock.unlock()

        if let failureReason {
            NearaLog.audio.error("Encoder stopped: \(failureReason, privacy: .public)")
            onFailure(failureReason)
            return
        }

        for message in outgoingMessages {
            guard scope.isActive else { return }

            onEncodedMessage(message)
        }
    }

    func shutdown() {
        outputLock.lock()
        defer { outputLock.unlock() }

        guard !stopped else { return }

        stopped = true
        opusEncoder = nil
        converter = nil
        inputFormat = nil
        canonicalPCMFormat = nil
        configurationSent = false
    }
}
