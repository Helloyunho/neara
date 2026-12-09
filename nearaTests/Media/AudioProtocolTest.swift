//
//  AudioProtocolTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct AudioProtocolTest {
    enum TestError: Error {
        case failed(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        func check(
            _ condition: Bool,
            _ description: String
        ) throws {
            guard condition else {
                throw TestError.failed(description)
            }

            print("[AudioProtocol] PASS:", description)
        }

        // MARK: - AudioConfiguration round-trip

        let stereo48k = AudioConfiguration(
            sampleRate: 48_000,
            channelCount: 2,
            magicCookie: Data([0x11, 0x90])
        )

        let encoded48k = stereo48k.serialize()

        try check(
            encoded48k
                == Data([
                    0x00, 0x00, 0xBB, 0x80,
                    0x02,
                    0x00, 0x02,
                    0x11, 0x90,
                ]),
            "48 kHz stereo wire encoding"
        )

        try check(
            AudioConfiguration.deserialize(encoded48k)
                == stereo48k,
            "48 kHz stereo round-trip"
        )

        let mono44k = AudioConfiguration(
            sampleRate: 44_100,
            channelCount: 1,
            magicCookie: Data(repeating: 0xAB, count: 64)
        )

        try check(
            AudioConfiguration.deserialize(
                mono44k.serialize()
            ) == mono44k,
            "44.1 kHz mono max-cookie round-trip"
        )

        // MARK: - AudioConfiguration rejections

        let badSampleRate = AudioConfiguration(
            sampleRate: 22_050,
            channelCount: 2,
            magicCookie: Data([0x11, 0x90])
        )

        try check(
            AudioConfiguration.deserialize(
                badSampleRate.serialize()
            ) == nil,
            "22050 Hz rejected"
        )

        let zeroChannels = AudioConfiguration(
            sampleRate: 48_000,
            channelCount: 0,
            magicCookie: Data([0x11, 0x90])
        )

        try check(
            AudioConfiguration.deserialize(
                zeroChannels.serialize()
            ) == nil,
            "0 channels rejected"
        )

        let threeChannels = AudioConfiguration(
            sampleRate: 48_000,
            channelCount: 3,
            magicCookie: Data([0x11, 0x90])
        )

        try check(
            AudioConfiguration.deserialize(
                threeChannels.serialize()
            ) == nil,
            "3 channels rejected"
        )

        let emptyCookie = AudioConfiguration(
            sampleRate: 48_000,
            channelCount: 2,
            magicCookie: Data()
        )

        try check(
            AudioConfiguration.deserialize(
                emptyCookie.serialize()
            ) == nil,
            "Empty cookie rejected"
        )

        let oversizedCookie = AudioConfiguration(
            sampleRate: 48_000,
            channelCount: 2,
            magicCookie: Data(repeating: 0x01, count: 65)
        )

        try check(
            AudioConfiguration.deserialize(
                oversizedCookie.serialize()
            ) == nil,
            "65-byte cookie rejected"
        )

        try check(
            AudioConfiguration.deserialize(Data()) == nil,
            "Empty payload rejected"
        )

        try check(
            AudioConfiguration.deserialize(
                Data(encoded48k.prefix(6))
            ) == nil,
            "Truncated header rejected"
        )

        try check(
            AudioConfiguration.deserialize(
                Data(encoded48k.dropLast())
            ) == nil,
            "Truncated cookie rejected"
        )

        var trailing = encoded48k
        trailing.append(0x00)

        try check(
            AudioConfiguration.deserialize(trailing) == nil,
            "Trailing byte rejected"
        )

        // MARK: - SessionCapabilities

        let videoAndAudio: SessionCapabilities = [
            .videoStreaming,
            .audioStreaming,
        ]

        try videoAndAudio.validate()
        try check(
            true,
            "[.videoStreaming, .audioStreaming] validates"
        )

        do {
            try SessionCapabilities.audioStreaming.validate()
            throw TestError.failed(
                "[.audioStreaming] alone should throw"
            )
        } catch SessionAuthorizationError
            .invalidCapabilityCombination
        {
            try check(
                true,
                "[.audioStreaming] alone throws invalidCapabilityCombination"
            )
        }

        do {
            try SessionCapabilities(rawValue: 0x80).validate()
            throw TestError.failed(
                "raw 0x80 should throw unknownCapabilities"
            )
        } catch SessionAuthorizationError
            .unknownCapabilities
        {
            try check(
                true,
                "raw 0x80 throws unknownCapabilities"
            )
        }

        // MARK: - SessionMessagePolicy

        guard
            let configPolicy = SessionMessagePolicy.policy(
                for: .audioConfiguration
            )
        else {
            throw TestError.failed(
                "Missing policy for .audioConfiguration"
            )
        }

        try check(
            configPolicy.senderRole == .host
                && configPolicy.requiredCapability == .audioStreaming
                && !configPolicy.allowsEmptyPayload && configPolicy.maximumPayloadSize == 256,
            ".audioConfiguration policy matches spec"
        )

        guard
            let framePolicy = SessionMessagePolicy.policy(
                for: .audioFrame
            )
        else {
            throw TestError.failed(
                "Missing policy for .audioFrame"
            )
        }

        try check(
            framePolicy.senderRole == .host && framePolicy.requiredCapability == .audioStreaming
                && !framePolicy.allowsEmptyPayload && framePolicy.maximumPayloadSize == 8192,
            ".audioFrame policy matches spec"
        )

        print("[AudioProtocol] ALL CHECKS PASSED")
    }

    @Test func opusRoundTripAndPLC() throws {
        let config = AudioConfiguration.opus(sampleRate: 48_000, channelCount: 2)
        #expect(config.isOpus)
        #expect(AudioConfiguration.deserialize(config.serialize()) == config)

        let aacConfig = AudioConfiguration(
            sampleRate: 48_000, channelCount: 2, magicCookie: Data([0x11, 0x90]))
        #expect(!aacConfig.isOpus)

        let encoder = try OpusAudioEncoder()
        let decoder = try OpusAudioDecoder()

        // Generate 20 ms (960 stereo frames = 2 x 10 ms Opus packets) of a 440 Hz sine wave.
        let totalFrames = OpusAudioEncoder.samplesPerFrame * 2
        var pcm = [Float](repeating: 0, count: totalFrames * 2)
        for i in 0..<totalFrames {
            let sample = sinf(2 * .pi * 440 * Float(i) / 48_000) * 0.5
            pcm[i * 2] = sample
            pcm[i * 2 + 1] = sample
        }

        let packets = try pcm.withUnsafeBufferPointer {
            try encoder.encode(interleavedFloat32: $0)
        }
        #expect(packets.count == 2)
        for packet in packets {
            #expect(!packet.isEmpty)
            #expect(packet.count <= OpusAudioEncoder.maximumPacketBytes)

            let decoded = try decoder.decode(packet)
            #expect(decoded.frameCount == OpusAudioEncoder.samplesPerFrame)
            #expect(decoded.samples.count == OpusAudioEncoder.samplesPerFrame * 2)
        }

        // Verify native Opus Packet Loss Concealment produces a valid 10 ms frame.
        let plc = try decoder.decodePLC()
        #expect(plc.frameCount == OpusAudioEncoder.samplesPerFrame)
        #expect(plc.samples.count == OpusAudioEncoder.samplesPerFrame * 2)
    }
}
