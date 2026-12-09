//
//  ConcurrentSessionPolicyTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct ConcurrentSessionPolicyTest {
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

            print("[ConcurrentSessionPolicy] PASS:", description)
        }

        func fingerprint(_ byte: UInt8) -> Data {
            Data(repeating: byte, count: 32)
        }

        func summary(
            _ byte: UInt8,
            name: String
        ) -> ActiveSessionSummary {
            ActiveSessionSummary(
                connectionID: UUID(),
                fingerprint: fingerprint(byte),
                deviceName: name
            )
        }

        try check(
            ConcurrentSessionPolicy.maximumSessions == 4,
            "maximumSessions is 4"
        )

        // MARK: - noneActiveAccepts

        try check(
            ConcurrentSessionPolicy.decide(
                requesterFingerprint: fingerprint(0x01),
                allowConcurrent: false,
                active: []
            ) == .accept
                && ConcurrentSessionPolicy.decide(
                    requesterFingerprint: fingerprint(0x01),
                    allowConcurrent: true,
                    active: []
                ) == .accept,
            "noneActiveAccepts"
        )

        // MARK: - offWithOneActiveIsBusyWithName

        let ipadA = summary(0x01, name: "iPad Air")
        let ipadB = summary(0x02, name: "iPad Pro")
        let ipadC = summary(0x03, name: "iPad mini")
        let ipadD = summary(0x04, name: "Studio iPad")

        try check(
            ConcurrentSessionPolicy.decide(
                requesterFingerprint: fingerprint(0x02),
                allowConcurrent: false,
                active: [ipadA]
            ) == .busy(deviceName: "iPad Air"),
            "offWithOneActiveIsBusyWithName"
        )

        // MARK: - onWithThreeActiveAccepts

        try check(
            ConcurrentSessionPolicy.decide(
                requesterFingerprint: fingerprint(0x04),
                allowConcurrent: true,
                active: [ipadA, ipadB, ipadC]
            ) == .accept,
            "onWithThreeActiveAccepts"
        )

        // MARK: - onWithFourActiveIsBusyWithoutName

        try check(
            ConcurrentSessionPolicy.decide(
                requesterFingerprint: fingerprint(0x05),
                allowConcurrent: true,
                active: [ipadA, ipadB, ipadC, ipadD]
            ) == .busy(deviceName: nil),
            "onWithFourActiveIsBusyWithoutName"
        )

        // MARK: - sameFingerprintIsIgnored

        try check(
            ConcurrentSessionPolicy.decide(
                requesterFingerprint: fingerprint(0x01),
                allowConcurrent: false,
                active: [ipadA]
            ) == .accept,
            "sameFingerprintIsIgnored"
        )

        try check(
            ConcurrentSessionPolicy.decide(
                requesterFingerprint: fingerprint(0x01),
                allowConcurrent: true,
                active: [ipadA, ipadB, ipadC, ipadD]
            ) == .accept,
            "sameFingerprintIsIgnored even at maximumSessions when concurrent is on"
        )

        // MARK: - offWithSeveralActiveNamesFirst

        try check(
            ConcurrentSessionPolicy.decide(
                requesterFingerprint: fingerprint(0x05),
                allowConcurrent: false,
                active: [ipadA, ipadB, ipadC]
            ) == .busy(deviceName: "iPad Air"),
            "offWithSeveralActiveNamesFirst"
        )

        print("[ConcurrentSessionPolicy] ALL CHECKS PASSED")
    }
}
