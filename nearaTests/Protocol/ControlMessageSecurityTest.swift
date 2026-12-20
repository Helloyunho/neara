//
//  ControlMessageSecurityTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct ControlMessageSecurityTest {
    private enum TestError: Error {
        case unexpectedAcceptance(String)
    }

    private static func expectRejected(
        _ name: String,
        operation: () throws -> Void
    ) throws {
        do {
            try operation()
        } catch {
            print(
                "[ControlTest] \(name): PASS",
                "(\(error))"
            )

            return
        }

        throw TestError.unexpectedAcceptance(name)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        try testMalformedRequests()
        try testCapabilityValidation()
        try testGrantValidation()
        try testDenialValidation()
        try testTerminationValidation()

        print("[ControlTest] All control tests passed")
    }

    private static func testMalformedRequests() throws {
        let pairingRequestID = UUID()

        let validRequest = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            requestedCapabilities: .all
        )

        let payload = try validRequest.serialize()

        let decoded = try SessionRequest.deserialize(
            payload
        )

        #expect(decoded == validRequest)

        print("[ControlTest] Valid request round-trip: PASS")

        try expectRejected("Malformed JSON rejected") {
            _ = try SessionRequest.deserialize(
                Data("{broken json".utf8)
            )
        }

        try expectRejected("Missing fields rejected") {
            _ = try SessionRequest.deserialize(
                Data("{}".utf8)
            )
        }

        try expectRejected("Empty request rejected") {
            _ = try SessionRequest.deserialize(Data())
        }

        try expectRejected("Oversized request rejected") {
            _ = try SessionRequest.deserialize(
                Data(repeating: 0x41, count: 4097)
            )
        }

        let unsupportedRequest = SessionRequest(
            version: 255,
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            requestedCapabilities: .all
        )

        try expectRejected("Unsupported request version") {
            try unsupportedRequest.validate(
                expectedPairingRequestID: pairingRequestID
            )
        }

        try expectRejected("Incorrect pairing identity") {
            try validRequest.validate(
                expectedPairingRequestID: UUID()
            )
        }
    }

    private static func testCapabilityValidation() throws {
        try SessionCapabilities.videoStreaming.validate()
        try SessionCapabilities.all.validate()

        print("[ControlTest] Valid capabilities accepted: PASS")

        try expectRejected("Empty capabilities rejected") {
            try SessionCapabilities(
                rawValue: 0
            ).validate()
        }

        try expectRejected("Touch-only capabilities rejected") {
            try SessionCapabilities.touchInput.validate()
        }

        try expectRejected("Keyboard-only capabilities rejected") {
            try SessionCapabilities.keyboardInput.validate()
        }

        try expectRejected("Audio-only capabilities rejected") {
            try SessionCapabilities.audioStreaming.validate()
        }

        try expectRejected("Touch and keyboard without video rejected") {
            try SessionCapabilities([
                .touchInput,
                .keyboardInput,
            ]).validate()
        }

        try SessionCapabilities(
            rawValue: 0
        ).validate(allowEmpty: true)

        // Exhaustively test every known bitmask and the first unknown bit.

        for rawValue in UInt16.min...0x3FF {
            let capabilities = SessionCapabilities(
                rawValue: rawValue
            )

            // Video (bit 0) plus any mix of the eight optional capabilities.
            if rawValue <= 0x1FF && rawValue & 1 == 1 {
                try capabilities.validate()
                continue
            }

            do {
                try capabilities.validate()
            } catch {
                continue
            }

            throw TestError.unexpectedAcceptance(
                "Capability bitmask \(rawValue)"
            )
        }

        print("[ControlTest] All 256 capability bitmasks: PASS")
    }

    private static func testGrantValidation() throws {
        let request = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: UUID(),
            requestedCapabilities: .videoStreaming
        )

        let validGrant = SessionGrant(
            version: 1,
            sessionID: UUID(),
            requestID: request.requestID,
            pairingRequestID: request.pairingRequestID,
            grantedCapabilities: .videoStreaming
        )

        try validGrant.validate(against: request)

        let payload = try validGrant.serialize()

        let decoded = try SessionGrant.deserialize(
            payload
        )

        #expect(decoded == validGrant)

        print("[ControlTest] Valid grant round-trip: PASS")

        let escalatedGrant = SessionGrant(
            version: 1,
            sessionID: UUID(),
            requestID: request.requestID,
            pairingRequestID: request.pairingRequestID,
            grantedCapabilities: .all
        )

        try expectRejected("Capability escalation rejected") {
            try escalatedGrant.validate(against: request)
        }

        let wrongRequestGrant = SessionGrant(
            version: 1,
            sessionID: UUID(),
            requestID: UUID(),
            pairingRequestID: request.pairingRequestID,
            grantedCapabilities: .videoStreaming
        )

        try expectRejected("Wrong grant request ID") {
            try wrongRequestGrant.validate(against: request)
        }

        let wrongPairingGrant = SessionGrant(
            version: 1,
            sessionID: UUID(),
            requestID: request.requestID,
            pairingRequestID: UUID(),
            grantedCapabilities: .videoStreaming
        )

        try expectRejected("Wrong grant pairing ID") {
            try wrongPairingGrant.validate(against: request)
        }

        let unsupportedGrant = SessionGrant(
            version: 255,
            sessionID: UUID(),
            requestID: request.requestID,
            pairingRequestID: request.pairingRequestID,
            grantedCapabilities: .videoStreaming
        )

        try expectRejected("Unsupported grant version") {
            try unsupportedGrant.validate(against: request)
        }

        try expectRejected("Malformed grant JSON") {
            _ = try SessionGrant.deserialize(
                Data("[]".utf8)
            )
        }
    }

    private static func testDenialValidation() throws {
        let request = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: UUID(),
            requestedCapabilities: .all
        )

        let validDenial = SessionDenial(
            version: 1,
            requestID: request.requestID,
            pairingRequestID: request.pairingRequestID,
            reason: .declined
        )

        try validDenial.validate(against: request)

        print("[ControlTest] Valid denial accepted: PASS")

        let wrongDenial = SessionDenial(
            version: 1,
            requestID: UUID(),
            pairingRequestID: request.pairingRequestID,
            reason: .declined
        )

        try expectRejected("Wrong denial request ID") {
            try wrongDenial.validate(against: request)
        }

        let wrongPairingDenial = SessionDenial(
            version: 1,
            requestID: request.requestID,
            pairingRequestID: UUID(),
            reason: .timedOut
        )

        try expectRejected("Wrong denial pairing ID") {
            try wrongPairingDenial.validate(against: request)
        }

        try expectRejected("Malformed denial JSON") {
            _ = try SessionDenial.deserialize(
                Data("{}".utf8)
            )
        }
    }

    private static func testTerminationValidation() throws {
        let grant = SessionGrant(
            version: 1,
            sessionID: UUID(),
            requestID: UUID(),
            pairingRequestID: UUID(),
            grantedCapabilities: .all
        )

        let validEnd = SessionEnd(
            version: 1,
            sessionID: grant.sessionID,
            pairingRequestID: grant.pairingRequestID,
            terminationID: UUID(),
            reason: .userEnded
        )

        try validEnd.validate(against: grant)

        print("[ControlTest] Valid termination accepted: PASS")

        let wrongSessionEnd = SessionEnd(
            version: 1,
            sessionID: UUID(),
            pairingRequestID: grant.pairingRequestID,
            terminationID: UUID(),
            reason: .userEnded
        )

        try expectRejected("Wrong termination session ID") {
            try wrongSessionEnd.validate(against: grant)
        }

        let wrongPairingEnd = SessionEnd(
            version: 1,
            sessionID: grant.sessionID,
            pairingRequestID: UUID(),
            terminationID: UUID(),
            reason: .userEnded
        )

        try expectRejected("Wrong termination pairing ID") {
            try wrongPairingEnd.validate(against: grant)
        }

        try expectRejected("Malformed termination JSON") {
            _ = try SessionEnd.deserialize(
                Data("{}".utf8)
            )
        }
    }
}
