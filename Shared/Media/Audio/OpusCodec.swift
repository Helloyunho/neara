//
//  OpusCodec.swift
//  neara
//
//  Created by Helloyunho on 12/7/26.
//

import Foundation
import Copus

enum OpusCodecError: Error, Equatable {
    case encoderCreationFailed(Int32)
    case decoderCreationFailed(Int32)
    case encodeFailed(Int32)
    case decodeFailed(Int32)
}

/// Low-delay 10 ms Opus encoder (48 kHz stereo by default) wrapping `libopus`.
nonisolated final class OpusAudioEncoder {
    // MARK: - Private Properties

    private let encoder: OpaquePointer
    private var pendingSamples: [Float] = []
    private var packetBuffer: [UInt8]

    // MARK: - Properties

    static let defaultSampleRate: Int32 = 48_000
    static let defaultChannelCount: Int32 = 2
    /// 10 ms at 48 kHz = 480 samples per channel.
    static let frameDurationMs = 10
    static let samplesPerFrame = 480
    static let maximumPacketBytes = 1275

    let sampleRate: Int32
    let channelCount: Int32
    let samplesPerFrame: Int

    // MARK: - Initialization

    init(
        sampleRate: Int32 = OpusAudioEncoder.defaultSampleRate,
        channelCount: Int32 = OpusAudioEncoder.defaultChannelCount,
        samplesPerFrame: Int = OpusAudioEncoder.samplesPerFrame
    ) throws {
        var error: Int32 = 0
        guard
            let created = opus_encoder_create(
                sampleRate, channelCount, OPUS_APPLICATION_RESTRICTED_LOWDELAY, &error),
            error == OPUS_OK
        else { throw OpusCodecError.encoderCreationFailed(error) }

        self.encoder = created
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.samplesPerFrame = samplesPerFrame
        self.packetBuffer = [UInt8](repeating: 0, count: Self.maximumPacketBytes)
    }

    // MARK: - Lifecycle

    deinit { opus_encoder_destroy(encoder) }

    // MARK: - Methods

    func encode(interleavedFloat32 samples: UnsafeBufferPointer<Float>) throws -> [Data] {
        guard !samples.isEmpty else { return [] }

        pendingSamples.append(contentsOf: samples)

        let frameFloatCount = samplesPerFrame * Int(channelCount)
        var packets: [Data] = []
        var offset = 0

        defer { if offset > 0 { pendingSamples.removeFirst(offset) } }

        while pendingSamples.count - offset >= frameFloatCount {
            let encodedLength: Int32 = pendingSamples.withUnsafeBufferPointer { pcmPtr in
                packetBuffer.withUnsafeMutableBufferPointer { outPtr in
                    opus_encode_float(
                        encoder, pcmPtr.baseAddress!.advanced(by: offset), Int32(samplesPerFrame),
                        outPtr.baseAddress!, Int32(outPtr.count))
                }
            }

            offset += frameFloatCount

            guard encodedLength >= 0 else { throw OpusCodecError.encodeFailed(encodedLength) }

            if encodedLength > 0 {
                packets.append(Data(packetBuffer[0..<Int(encodedLength)]))
            }
        }

        return packets
    }

    func reset() { pendingSamples.removeAll(keepingCapacity: true) }
}

/// Low-delay Opus decoder with native Packet Loss Concealment (PLC).
final class OpusAudioDecoder {
    // MARK: - Private Properties

    private let decoder: OpaquePointer
    private var decodeBuffer: [Float]

    // MARK: - Properties

    static let maximumFrameSize = 5760

    let sampleRate: Int32
    let channelCount: Int32

    // MARK: - Initialization

    init(
        sampleRate: Int32 = OpusAudioEncoder.defaultSampleRate,
        channelCount: Int32 = OpusAudioEncoder.defaultChannelCount
    ) throws {
        var error: Int32 = 0
        guard let created = opus_decoder_create(sampleRate, channelCount, &error), error == OPUS_OK
        else { throw OpusCodecError.decoderCreationFailed(error) }

        self.decoder = created
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.decodeBuffer = [Float](repeating: 0, count: Self.maximumFrameSize * Int(channelCount))
    }

    // MARK: - Lifecycle

    deinit { opus_decoder_destroy(decoder) }

    // MARK: - Methods

    func decode(_ packet: Data) throws -> (samples: [Float], frameCount: Int) {
        let decodedFrames: Int32 = packet.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            return decodeBuffer.withUnsafeMutableBufferPointer { pcmPtr in
                opus_decode_float(
                    decoder, bytes.baseAddress, Int32(packet.count), pcmPtr.baseAddress!,
                    Int32(Self.maximumFrameSize), 0)
            }
        }

        guard decodedFrames >= 0 else { throw OpusCodecError.decodeFailed(decodedFrames) }

        let totalFloats = Int(decodedFrames) * Int(channelCount)
        return (Array(decodeBuffer[0..<totalFloats]), Int(decodedFrames))
    }

    /// Synthesizes concealed PCM audio for a lost packet using Opus PLC.
    func decodePLC(frameCount: Int = OpusAudioEncoder.samplesPerFrame) throws -> (
        samples: [Float], frameCount: Int
    ) {
        let clampedFrames = min(max(1, frameCount), Self.maximumFrameSize)
        let decodedFrames: Int32 = decodeBuffer.withUnsafeMutableBufferPointer { pcmPtr in
            opus_decode_float(decoder, nil, 0, pcmPtr.baseAddress!, Int32(clampedFrames), 0)
        }

        guard decodedFrames >= 0 else { throw OpusCodecError.decodeFailed(decodedFrames) }

        let totalFloats = Int(decodedFrames) * Int(channelCount)
        return (Array(decodeBuffer[0..<totalFloats]), Int(decodedFrames))
    }
}
