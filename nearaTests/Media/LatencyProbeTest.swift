//
//  LatencyProbeTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct LatencyProbeTest {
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

            print("[LatencyProbe] PASS:", description)
        }

        // MARK: - LatencyProbe round-trip

        let probe = LatencyProbe(
            clientMicros: 0x0102_0304_0506_0708
        )
        let encodedProbe = probe.serialize()

        try check(
            encodedProbe
                == Data([
                    0x01, 0x02, 0x03, 0x04,
                    0x05, 0x06, 0x07, 0x08,
                ]),
            "LatencyProbe wire encoding is 8 bytes BE"
        )

        try check(
            LatencyProbe.deserialize(encodedProbe) == probe,
            "LatencyProbe round-trip"
        )

        let zeroProbe = LatencyProbe(clientMicros: 0)
        try check(
            LatencyProbe.deserialize(zeroProbe.serialize())
                == zeroProbe,
            "LatencyProbe zero round-trip"
        )

        let maxProbe = LatencyProbe(clientMicros: UInt64.max)
        try check(
            LatencyProbe.deserialize(maxProbe.serialize())
                == maxProbe,
            "LatencyProbe UInt64.max round-trip"
        )

        // MARK: - LatencyProbe wrong-length rejection

        for badLength in [0, 7, 9, 15, 17] {
            try check(
                LatencyProbe.deserialize(
                    Data(repeating: 0xAA, count: badLength)
                ) == nil,
                "LatencyProbe rejects \(badLength)-byte payload"
            )
        }

        // MARK: - LatencyProbeReply round-trip

        let reply = LatencyProbeReply(
            clientMicros: 0x0102_0304_0506_0708,
            hostCaptureMicros: 0x1112_1314_1516_1718
        )
        let encodedReply = reply.serialize()

        try check(
            encodedReply
                == Data([
                    0x01, 0x02, 0x03, 0x04,
                    0x05, 0x06, 0x07, 0x08,
                    0x11, 0x12, 0x13, 0x14,
                    0x15, 0x16, 0x17, 0x18,
                ]),
            "LatencyProbeReply wire encoding is 16 bytes BE"
        )

        try check(
            LatencyProbeReply.deserialize(encodedReply)
                == reply,
            "LatencyProbeReply round-trip"
        )

        let maxReply = LatencyProbeReply(
            clientMicros: UInt64.max,
            hostCaptureMicros: UInt64.max
        )
        try check(
            LatencyProbeReply.deserialize(maxReply.serialize())
                == maxReply,
            "LatencyProbeReply UInt64.max round-trip"
        )

        // MARK: - LatencyProbeReply wrong-length rejection

        for badLength in [0, 7, 8, 9, 15, 17] {
            try check(
                LatencyProbeReply.deserialize(
                    Data(repeating: 0xBB, count: badLength)
                ) == nil,
                "LatencyProbeReply rejects \(badLength)-byte payload"
            )
        }

        // MARK: - SessionMessagePolicy

        guard
            let probePolicy = SessionMessagePolicy.policy(
                for: .latencyProbe
            )
        else {
            throw TestError.failed(
                "Missing policy for .latencyProbe"
            )
        }

        try check(
            probePolicy.senderRole == .client
                && probePolicy.requiredCapability == .videoStreaming
                && !probePolicy.allowsEmptyPayload && probePolicy.minimumPayloadSize == 8
                && probePolicy.maximumPayloadSize == 8,
            ".latencyProbe policy matches spec"
        )

        guard
            let replyPolicy = SessionMessagePolicy.policy(
                for: .latencyProbeReply
            )
        else {
            throw TestError.failed(
                "Missing policy for .latencyProbeReply"
            )
        }

        try check(
            replyPolicy.senderRole == .host && replyPolicy.requiredCapability == .videoStreaming
                && !replyPolicy.allowsEmptyPayload && replyPolicy.minimumPayloadSize == 16
                && replyPolicy.maximumPayloadSize == 16,
            ".latencyProbeReply policy matches spec"
        )

        // MARK: - ClockOffsetEstimator

        var estimator = ClockOffsetEstimator()

        try check(
            estimator.offsetMicros == nil && estimator.bestRttMicros == nil,
            "Empty estimator returns nil"
        )

        // rtt = 20_000, offset = 500_000 + 10_000 - 1_020_000 = -510_000
        estimator.add(
            clientSend: 1_000_000,
            clientReceive: 1_020_000,
            hostMicros: 500_000
        )

        try check(
            estimator.bestRttMicros == 20_000 && estimator.offsetMicros == -510_000,
            "Single sample computes RTT and negative offset"
        )

        // Smaller RTT sample: rtt = 6_000, offset = 1_500_000 + 3_000 - 2_006_000 = -503_000
        estimator.add(
            clientSend: 2_000_000,
            clientReceive: 2_006_000,
            hostMicros: 1_500_000
        )

        // Larger RTT sample: should NOT replace min-RTT sample.
        estimator.add(
            clientSend: 3_000_000,
            clientReceive: 3_030_000,
            hostMicros: 2_500_000
        )

        try check(
            estimator.bestRttMicros == 6_000 && estimator.offsetMicros == -503_000,
            "Estimator picks min-RTT sample"
        )

        // Test sliding window of last 10 samples:
        // Start fresh, insert 1 ultra-low RTT sample, then 10 higher RTT samples.
        var windowEstimator = ClockOffsetEstimator()

        windowEstimator.add(
            clientSend: 100_000,
            clientReceive: 101_000,
            hostMicros: 500_000
        )

        try check(
            windowEstimator.bestRttMicros == 1_000 && windowEstimator.offsetMicros == 399_500,
            "Positive offset and initial min-RTT recorded"
        )

        for index in 0..<10 {
            let send = UInt64(1_000_000 + index * 1_000_000)
            let rtt = UInt64(10_000 + index * 2_000)
            let receive = send + rtt
            let host = UInt64(2_000_000 + index * 1_000_000)

            windowEstimator.add(
                clientSend: send,
                clientReceive: receive,
                hostMicros: host
            )
        }

        // First sample (rtt 1_000) must have been evicted;
        // smallest remaining is index 0: send=1_000_000, receive=1_010_000, host=2_000_000
        // rtt=10_000, offset = 2_000_000 + 5_000 - 1_010_000 = 995_000.
        try check(
            windowEstimator.bestRttMicros == 10_000 && windowEstimator.offsetMicros == 995_000,
            "Estimator keeps only the last 10 samples"
        )

        // Invalid sample with clientReceive < clientSend is ignored.
        windowEstimator.add(
            clientSend: 50_000_000,
            clientReceive: 49_000_000,
            hostMicros: 60_000_000
        )

        try check(
            windowEstimator.bestRttMicros == 10_000 && windowEstimator.offsetMicros == 995_000,
            "Estimator ignores inverted client timestamps"
        )

        print("[LatencyProbe] ALL CHECKS PASSED")
    }
}
