//
//  PairingDoorbellTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct PairingDoorbellTest {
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

            print("[PairingDoorbell] PASS:", description)
        }

        // MARK: - Request & reply round-trip

        let request = PairingDoorbellRequest(
            deviceName: "iPad Pro"
        )
        let requestData = try request.serialize()
        let decodedRequest = try PairingDoorbellRequest.deserialize(
            requestData
        )
        try check(
            decodedRequest == request && decodedRequest.version == 1
                && requestData.count <= PairingDoorbellRequest.maximumPayloadSize,
            "PairingDoorbellRequest round-trips cleanly"
        )

        let outcomes: [PairingDoorbellOutcome] = [
            .accepted,
            .busy,
            .screenLocked,
            .rateLimited,
        ]
        for outcome in outcomes {
            let reply = PairingDoorbellReply(outcome: outcome)
            let replyData = try reply.serialize()
            let decodedReply = try PairingDoorbellReply.deserialize(
                replyData
            )
            try check(
                decodedReply == reply && decodedReply.version == 1
                    && decodedReply.outcome == outcome,
                "PairingDoorbellReply(\(outcome.rawValue)) round-trips cleanly"
            )
        }

        // MARK: - >512 bytes rejected

        let oversizedRequest = Data(repeating: 0x20, count: 513)
        do {
            _ = try PairingDoorbellRequest.deserialize(oversizedRequest)
            throw TestError.failed(
                "Oversized request (>512 bytes) should have thrown"
            )
        } catch PairingDoorbellError.payloadTooLarge {
            try check(
                true,
                "Request payload >512 bytes rejected"
            )
        }

        let oversizedReply = Data(repeating: 0x20, count: 513)
        do {
            _ = try PairingDoorbellReply.deserialize(oversizedReply)
            throw TestError.failed(
                "Oversized reply (>512 bytes) should have thrown"
            )
        } catch PairingDoorbellError.payloadTooLarge {
            try check(
                true,
                "Reply payload >512 bytes rejected"
            )
        }

        // MARK: - Name >64 UTF-8 bytes rejected

        let exact64 = String(repeating: "a", count: 64)
        let exactRequest = PairingDoorbellRequest(deviceName: exact64)
        let exactDecoded = try PairingDoorbellRequest.deserialize(
            try exactRequest.serialize()
        )
        try check(
            exactDecoded.deviceName == exact64,
            "64-byte ASCII deviceName accepted"
        )

        let over64ASCII = String(repeating: "a", count: 65)
        do {
            _ = try PairingDoorbellRequest(
                deviceName: over64ASCII
            ).serialize()
            throw TestError.failed(
                "65-byte ASCII name should have thrown"
            )
        } catch PairingDoorbellError.invalidDeviceName {
            try check(
                true,
                "65-byte ASCII deviceName rejected on serialize"
            )
        }

        let rawOver64JSON = Data(
            "{\"version\":1,\"deviceName\":\"\(over64ASCII)\"}".utf8
        )
        do {
            _ = try PairingDoorbellRequest.deserialize(rawOver64JSON)
            throw TestError.failed(
                "65-byte ASCII name JSON should have thrown on deserialize"
            )
        } catch PairingDoorbellError.invalidDeviceName {
            try check(
                true,
                "65-byte ASCII deviceName rejected on deserialize"
            )
        }

        // 22 Korean syllables = 66 UTF-8 bytes (>64 bytes even though 22 chars).
        let over64UTF8 = String(repeating: "가", count: 22)
        do {
            _ = try PairingDoorbellRequest(
                deviceName: over64UTF8
            ).serialize()
            throw TestError.failed(
                "Multi-byte UTF-8 name >64 bytes should have thrown"
            )
        } catch PairingDoorbellError.invalidDeviceName {
            try check(
                true,
                "Multi-byte UTF-8 deviceName >64 bytes rejected"
            )
        }

        do {
            _ = try PairingDoorbellRequest(deviceName: "   ").serialize()
            throw TestError.failed(
                "Whitespace-only name should have thrown"
            )
        } catch PairingDoorbellError.invalidDeviceName {
            try check(
                true,
                "Blank deviceName rejected"
            )
        }

        // MARK: - Wrong version rejected

        let wrongVersionRequest = Data(
            "{\"version\":2,\"deviceName\":\"iPad\"}".utf8
        )
        do {
            _ = try PairingDoorbellRequest.deserialize(
                wrongVersionRequest
            )
            throw TestError.failed(
                "Unsupported request version should have thrown"
            )
        } catch PairingDoorbellError.unsupportedVersion {
            try check(
                true,
                "Wrong request version rejected"
            )
        }

        let wrongVersionReply = Data(
            "{\"version\":2,\"outcome\":\"accepted\"}".utf8
        )
        do {
            _ = try PairingDoorbellReply.deserialize(
                wrongVersionReply
            )
            throw TestError.failed(
                "Unsupported reply version should have thrown"
            )
        } catch PairingDoorbellError.unsupportedVersion {
            try check(
                true,
                "Wrong reply version rejected"
            )
        }

        // MARK: - doorbellRateLimit

        let start = ContinuousClock().now
        var limiter = PairingDoorbellLimiter()

        try check(
            limiter.admit(now: start),
            "doorbellRateLimit: first admit succeeds"
        )

        try check(
            !limiter.admit(now: start.advanced(by: .seconds(1))),
            "doorbellRateLimit: second admit 1s later rejected"
        )

        try check(
            !limiter.admit(now: start.advanced(by: .seconds(9))),
            "doorbellRateLimit: admit at 9s still rejected"
        )

        try check(
            limiter.admit(now: start.advanced(by: .seconds(10))),
            "doorbellRateLimit: admits again after 10s interval"
        )

        // Fill the remaining 18 slots (total 20 within an hour).
        var allWithinCap = true
        for index in 2..<20 {
            let timestamp = start.advanced(
                by: .seconds(index * 10)
            )
            if !limiter.admit(now: timestamp) {
                allWithinCap = false
                break
            }
        }
        try check(
            allWithinCap,
            "doorbellRateLimit: admits up to 20 requests within an hour"
        )

        // 21st within an hour is rejected even after waiting >10s.
        let twentyFirstTime = start.advanced(by: .seconds(210))
        try check(
            !limiter.admit(now: twentyFirstTime),
            "doorbellRateLimit: 21st admit within an hour rejected"
        )

        // Once the oldest admit falls outside the 1-hour window, admit succeeds again.
        let afterHour = start.advanced(by: .seconds(3600))
        try check(
            limiter.admit(now: afterHour),
            "doorbellRateLimit: admits again after 1-hour window rolls over"
        )

        // Per-source isolation: one noisy IP hitting its cap does not block another IP.
        var perSource = PairingDoorbellLimiter(
            minimumInterval: .seconds(10), maximumPerHour: 30, maximumPerSourcePerHour: 2
        )
        try check(
            perSource.admit(source: "10.0.0.99", now: start),
            "perSource: first request from A admitted"
        )
        try check(
            !perSource.admit(source: "10.0.0.99", now: start.advanced(by: .seconds(1))),
            "perSource: A cooldown enforced"
        )
        try check(
            perSource.admit(source: "10.0.0.2", now: start.advanced(by: .seconds(1))),
            "perSource: B is not blocked by A's cooldown"
        )
        try check(
            perSource.admit(source: "10.0.0.99", now: start.advanced(by: .seconds(10))),
            "perSource: second request from A admitted"
        )
        try check(
            !perSource.admit(source: "10.0.0.99", now: start.advanced(by: .seconds(20))),
            "perSource: A hits per-source cap"
        )
        try check(
            perSource.admit(source: "10.0.0.2", now: start.advanced(by: .seconds(20))),
            "perSource: B still admitted while A is capped"
        )

        // Bidi override & control characters in deviceName are rejected.
        do {
            _ = try PairingDoorbellRequest(deviceName: "iPad\u{202E}evil").serialize()
            throw TestError.failed("Bidi override in deviceName should have thrown")
        } catch PairingDoorbellError.invalidDeviceName {
            try check(true, "Bidi override in deviceName rejected")
        }
        do {
            _ = try PairingDoorbellRequest(deviceName: "iPad\u{0007}").serialize()
            throw TestError.failed("Control char in deviceName should have thrown")
        } catch PairingDoorbellError.invalidDeviceName {
            try check(true, "Control char in deviceName rejected")
        }

        print("[PairingDoorbell] ALL CHECKS PASSED")
    }
}
