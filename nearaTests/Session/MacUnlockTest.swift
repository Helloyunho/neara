//
//  MacUnlockTest.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import CryptoKit
import Foundation
import Testing

@testable import neara_Server

@Suite struct MacUnlockMessagesTest {
    @Test func messagesRoundTrip() throws {
        let id = UUID()
        let nonce = Data(repeating: 7, count: 32)
        let key = P256.Signing.PrivateKey().publicKey.x963Representation

        let status = MacUnlockStatus(isLocked: true, isAvailable: true, isEnrolled: false)
        #expect(try MacUnlockStatus.deserialize(status.serialize()) == status)

        let request = MacUnlockChallengeRequest(requestID: id)
        #expect(try MacUnlockChallengeRequest.deserialize(request.serialize()) == request)

        let challenge = MacUnlockChallenge(requestID: id, nonce: nonce, lifetimeSeconds: 30)
        #expect(try MacUnlockChallenge.deserialize(challenge.serialize()) == challenge)

        let proof = MacUnlockProof(
            requestID: id, nonce: nonce, signature: Data(repeating: 1, count: 70),
            enrollmentPublicKey: key)
        #expect(try MacUnlockProof.deserialize(proof.serialize()) == proof)

        let result = MacUnlockResult(requestID: id, outcome: .rateLimited)
        #expect(try MacUnlockResult.deserialize(result.serialize()) == result)
    }

    @Test func malformedPayloadsAreRejected() throws {
        let id = UUID()

        #expect(throws: SessionAuthorizationError.self) {
            _ = try MacUnlockChallenge(requestID: id, nonce: Data(count: 31), lifetimeSeconds: 30)
                .serialize()
        }

        #expect(throws: SessionAuthorizationError.self) {
            _ = try MacUnlockProof(
                requestID: id, nonce: Data(count: 32), signature: Data(count: 70),
                enrollmentPublicKey: Data(count: 65)
            ).serialize()
        }

        #expect(throws: SessionAuthorizationError.self) {
            _ = try MacUnlockResult.deserialize(Data())
        }

        #expect(throws: SessionAuthorizationError.self) {
            _ = try MacUnlockStatus.deserialize(Data(count: MacUnlockStatus.maximumPayloadSize + 1))
        }

        let futureVersion = MacUnlockResult(version: 2, requestID: id, outcome: .unlocked)
        #expect(throws: SessionAuthorizationError.self) { _ = try futureVersion.serialize() }
    }

    @Test func unknownOutcomeDecodesAsNotAllowed() throws {
        let json = Data(
            #"{"version":1,"requestID":"\#(UUID().uuidString)","outcome":"somethingNew"}"#.utf8)

        #expect(try MacUnlockResult.deserialize(json).outcome == .notAllowed)
    }

    @Test func messageTypesSurviveFraming() {
        for type in [
            MessageType.macUnlockStatus, .macUnlockChallengeRequest, .macUnlockChallenge,
            .macUnlockProof, .macUnlockResult,
        ] {
            let message = StreamMessage.control(type, payload: Data([1]))

            #expect(StreamMessage.deserialize(message.serialize())?.type == type)
            #expect(MessageLane(type) == .control)
        }
    }
}

@Suite struct MacUnlockCapabilityTest {
    private func authorizedGrant(_ capabilities: SessionCapabilities) -> (SessionGrant, UUID) {
        let connectionID = UUID()
        let grant = SessionGrant(
            version: 1, sessionID: UUID(), requestID: UUID(), pairingRequestID: UUID(),
            grantedCapabilities: capabilities)

        return (grant, connectionID)
    }

    @Test func defaultRequestExcludesUnlock() throws {
        #expect(!SessionCapabilities.all.contains(.macUnlock))
        try SessionCapabilities.known.validate()
        try SessionCapabilities([.videoStreaming, .macUnlock]).validate()

        #expect(throws: SessionAuthorizationError.self) {
            try SessionCapabilities(rawValue: 1 << 7 | 1).validate()
        }
    }

    @Test func unlockIsAskedForAndNeverImplicit() throws {
        let decision = try PermissionCeiling.decide(
            requested: [.videoStreaming, .macUnlock], savedGrant: .all)

        #expect(
            decision
                == .needsApproval(
                    requested: [.videoStreaming, .macUnlock], extra: [.macUnlock]))
    }

    @Test func gateRequiresTheCapability() throws {
        let (withoutUnlock, connectionID) = authorizedGrant(.all)
        let (withUnlock, _) = authorizedGrant([.videoStreaming, .macUnlock])

        let message = StreamMessage.control(
            .macUnlockChallengeRequest,
            payload: try MacUnlockChallengeRequest(requestID: UUID()).serialize())

        #expect(throws: SessionAuthorizationError.permissionDenied) {
            _ = try SessionMessageGate.wrapOutgoing(
                message, localRole: .client, connectionID: connectionID,
                authorizedConnectionID: connectionID, grant: withoutUnlock)
        }

        let wrapped = try SessionMessageGate.wrapOutgoing(
            message, localRole: .client, connectionID: connectionID,
            authorizedConnectionID: connectionID, grant: withUnlock)

        let unwrapped = try SessionMessageGate.unwrapIncoming(
            wrapped, localRole: .host, connectionID: connectionID,
            authorizedConnectionID: connectionID, grant: withUnlock)

        #expect(unwrapped.payload == message.payload)

        #expect(throws: SessionAuthorizationError.permissionDenied) {
            _ = try SessionMessageGate.unwrapIncoming(
                wrapped, localRole: .host, connectionID: connectionID,
                authorizedConnectionID: connectionID, grant: withoutUnlock)
        }
    }

    @Test func gateRejectsWrongDirection() throws {
        let (grant, connectionID) = authorizedGrant([.videoStreaming, .macUnlock])
        let proof = StreamMessage.control(.macUnlockProof, payload: Data([1]))

        #expect(throws: SessionAuthorizationError.invalidMessageDirection) {
            _ = try SessionMessageGate.wrapOutgoing(
                proof, localRole: .host, connectionID: connectionID,
                authorizedConnectionID: connectionID, grant: grant)
        }

        let status = StreamMessage.control(
            .macUnlockStatus,
            payload: try MacUnlockStatus(isLocked: true, isAvailable: true, isEnrolled: true)
                .serialize())

        #expect(throws: SessionAuthorizationError.invalidMessageDirection) {
            _ = try SessionMessageGate.wrapOutgoing(
                status, localRole: .client, connectionID: connectionID,
                authorizedConnectionID: connectionID, grant: grant)
        }
    }

    @Test func gateRejectsOversizedPayload() throws {
        let (grant, connectionID) = authorizedGrant([.videoStreaming, .macUnlock])
        let oversized = StreamMessage.control(
            .macUnlockProof, payload: Data(count: MacUnlockProof.maximumPayloadSize + 1))

        #expect(throws: SessionAuthorizationError.invalidPayloadSize) {
            _ = try SessionMessageGate.wrapOutgoing(
                oversized, localRole: .client, connectionID: connectionID,
                authorizedConnectionID: connectionID, grant: grant)
        }
    }
}

@Suite struct MacUnlockAuthorizerTest {
    private let sessionID = UUID()
    private let client = Data(repeating: 1, count: 32)
    private let host = Data(repeating: 2, count: 32)
    private let key = P256.Signing.PrivateKey()
    private let t0 = ContinuousClock.now

    private func issue(
        _ authorizer: inout MacUnlockAuthorizer, at now: ContinuousClock.Instant
    ) throws -> MacUnlockChallenge {
        let request = MacUnlockChallengeRequest(requestID: UUID())

        guard case .issued(let challenge) = try authorizer.issueChallenge(for: request, now: now)
        else { throw SessionAuthorizationError.invalidState }

        return challenge
    }

    private func proof(
        for challenge: MacUnlockChallenge, signedWith signer: P256.Signing.PrivateKey? = nil,
        sessionID: UUID? = nil, enroll: Bool
    ) throws -> MacUnlockProof {
        let signer = signer ?? key
        let payload = MacUnlockSignature.signedPayload(
            sessionID: sessionID ?? self.sessionID, clientFingerprint: client,
            hostFingerprint: host, nonce: challenge.nonce)
        let signature = try signer.signature(for: payload).derRepresentation

        return MacUnlockProof(
            requestID: challenge.requestID, nonce: challenge.nonce, signature: signature,
            enrollmentPublicKey: enroll ? signer.publicKey.x963Representation : nil)
    }

    private func verify(
        _ authorizer: inout MacUnlockAuthorizer, _ proof: MacUnlockProof, enrolled: Data?,
        at now: ContinuousClock.Instant
    ) -> MacUnlockAuthorizer.ProofVerdict {
        authorizer.verify(
            proof, sessionID: sessionID, clientFingerprint: client, hostFingerprint: host,
            enrolledPublicKey: enrolled, now: now)
    }

    @Test func firstProofEnrollsThenKnownKeyUnlocks() throws {
        var authorizer = MacUnlockAuthorizer()
        let publicKey = key.publicKey.x963Representation

        let first = try issue(&authorizer, at: t0)
        let built1 = try proof(for: first, enroll: true)
        #expect(verify(&authorizer, built1, enrolled: nil, at: t0)
                == .accepted(newPublicKey: publicKey))

        let second = try issue(&authorizer, at: t0 + .seconds(2))
        let built2 = try proof(for: second, enroll: false)
        #expect(verify(&authorizer, built2, enrolled: publicKey,
                at: t0 + .seconds(2)) == .accepted(newPublicKey: nil))
    }

    @Test func proofIsSingleUse() throws {
        var authorizer = MacUnlockAuthorizer()
        let challenge = try issue(&authorizer, at: t0)
        let valid = try proof(for: challenge, enroll: true)

        #expect(verify(&authorizer, valid, enrolled: nil, at: t0) != .rejected(.expired))
        #expect(verify(&authorizer, valid, enrolled: nil, at: t0) == .rejected(.expired))
    }

    @Test func proofWithoutChallengeIsExpired() throws {
        var authorizer = MacUnlockAuthorizer()
        let stray = MacUnlockChallenge(requestID: UUID(), nonce: Data(count: 32), lifetimeSeconds: 30)

        let built3 = try proof(for: stray, enroll: true)
        #expect(verify(&authorizer, built3, enrolled: nil, at: t0)
                == .rejected(.expired))
    }

    @Test func challengeExpires() throws {
        var authorizer = MacUnlockAuthorizer()
        let challenge = try issue(&authorizer, at: t0)

        let built4 = try proof(for: challenge, enroll: true)
        #expect(verify(&authorizer, built4, enrolled: nil,
                at: t0 + MacUnlockAuthorizer.challengeLifetime + .seconds(1)) == .rejected(.expired)
        )
    }

    @Test func requestIDsCannotBeReplayed() throws {
        var authorizer = MacUnlockAuthorizer()
        let request = MacUnlockChallengeRequest(requestID: UUID())

        _ = try authorizer.issueChallenge(for: request, now: t0)

        #expect(throws: SessionAuthorizationError.replayedRequest) {
            _ = try authorizer.issueChallenge(for: request, now: t0 + .seconds(5))
        }

        authorizer.beginSession()
        _ = try authorizer.issueChallenge(for: request, now: t0 + .seconds(10))
    }

    @Test func requestFloodIsCapped() throws {
        var authorizer = MacUnlockAuthorizer()

        for index in 0..<MacUnlockAuthorizer.maximumRequestsPerSession {
            _ = try authorizer.issueChallenge(
                for: MacUnlockChallengeRequest(requestID: UUID()),
                now: t0 + .seconds(2 * index))
        }

        #expect(throws: SessionAuthorizationError.requestLimitExceeded) {
            _ = try authorizer.issueChallenge(
                for: MacUnlockChallengeRequest(requestID: UUID()), now: t0 + .seconds(100_000))
        }
    }

    @Test func challengesAreRateLimited() throws {
        var authorizer = MacUnlockAuthorizer()

        _ = try issue(&authorizer, at: t0)

        let tooSoon = try authorizer.issueChallenge(
            for: MacUnlockChallengeRequest(requestID: UUID()), now: t0 + .milliseconds(200))
        #expect(tooSoon == .rejected(.rateLimited))
    }

    @Test func knownRefusalsStillCountAsRequests() throws {
        var authorizer = MacUnlockAuthorizer()
        let request = MacUnlockChallengeRequest(requestID: UUID())

        #expect(
            try authorizer.issueChallenge(for: request, refusal: .notLocked, now: t0)
                == .rejected(.notLocked))

        #expect(throws: SessionAuthorizationError.replayedRequest) {
            _ = try authorizer.issueChallenge(for: request, now: t0 + .seconds(5))
        }
    }

    @Test func badSignaturesLockTheDeviceOut() throws {
        var authorizer = MacUnlockAuthorizer()
        let enrolled = key.publicKey.x963Representation
        let attacker = P256.Signing.PrivateKey()
        var now = t0

        for _ in 0..<MacUnlockAuthorizer.maximumFailedProofs {
            let challenge = try issue(&authorizer, at: now)

            let built5 = try proof(for: challenge, signedWith: attacker, enroll: false)
        #expect(verify(&authorizer, built5,
                    enrolled: enrolled, at: now) == .rejected(.invalidProof))

            now = now + .seconds(2)
        }

        let blocked = try authorizer.issueChallenge(
            for: MacUnlockChallengeRequest(requestID: UUID()), now: now)
        #expect(blocked == .rejected(.rateLimited))

        now = now + MacUnlockAuthorizer.lockoutDuration + .seconds(1)

        let challenge = try issue(&authorizer, at: now)
        let built6 = try proof(for: challenge, enroll: false)
        #expect(verify(&authorizer, built6, enrolled: enrolled, at: now)
                == .accepted(newPublicKey: nil))
    }

    @Test func proofIsBoundToTheSession() throws {
        var authorizer = MacUnlockAuthorizer()
        let challenge = try issue(&authorizer, at: t0)
        let otherSession = try proof(for: challenge, sessionID: UUID(), enroll: true)

        #expect(verify(&authorizer, otherSession, enrolled: nil, at: t0) == .rejected(.invalidProof))
    }

    @Test func enrolledKeyCannotBeReplacedByTheDevice() throws {
        var authorizer = MacUnlockAuthorizer()
        let enrolled = key.publicKey.x963Representation
        let replacement = P256.Signing.PrivateKey()
        let challenge = try issue(&authorizer, at: t0)

        let built7 = try proof(for: challenge, signedWith: replacement, enroll: true)
        #expect(verify(&authorizer, built7,
                enrolled: enrolled, at: t0) == .rejected(.invalidProof))
    }

    @Test func unenrolledDeviceMustOfferAKey() throws {
        var authorizer = MacUnlockAuthorizer()
        let challenge = try issue(&authorizer, at: t0)

        let built8 = try proof(for: challenge, enroll: false)
        #expect(verify(&authorizer, built8, enrolled: nil, at: t0)
                == .rejected(.invalidProof))
    }
}

@Suite struct PasswordKeystrokesTest {
    @Test func mapsUSLayout() {
        #expect(PasswordKeystrokes.key(for: "a")! == (0x04, false))
        #expect(PasswordKeystrokes.key(for: "Z")! == (0x1D, true))
        #expect(PasswordKeystrokes.key(for: "1")! == (0x1E, false))
        #expect(PasswordKeystrokes.key(for: "0")! == (0x27, false))
        #expect(PasswordKeystrokes.key(for: "!")! == (0x1E, true))
        #expect(PasswordKeystrokes.key(for: "(")! == (0x26, true))
        #expect(PasswordKeystrokes.key(for: "_")! == (0x2D, true))
        #expect(PasswordKeystrokes.key(for: " ")! == (0x2C, false))
        #expect(PasswordKeystrokes.key(for: "é") == nil)
        #expect(PasswordKeystrokes.key(for: "한") == nil)
    }

    @Test func everyPrintableASCIICharacterIsTypable() {
        for value in 0x20...0x7E {
            #expect(PasswordKeystrokes.key(for: Character(UnicodeScalar(UInt8(value)))) != nil)
        }
    }

    @Test func snapshotsReleaseBetweenRepeatedKeysAndEndWithReturn() throws {
        let snapshots = try #require(PasswordKeystrokes.snapshots(for: "aaB"))

        #expect(snapshots.count == 8)
        #expect(snapshots[0] == KeyboardInput(modifiers: 0, keys: [0x04]))
        #expect(snapshots[1] == .released)
        #expect(snapshots[2] == KeyboardInput(modifiers: 0, keys: [0x04]))
        #expect(snapshots[4] == KeyboardInput(modifiers: PasswordKeystrokes.leftShift, keys: [0x05]))
        #expect(snapshots[6] == KeyboardInput(modifiers: 0, keys: [PasswordKeystrokes.returnUsage]))
        #expect(snapshots.allSatisfy { $0.isValid })
    }

    @Test func rejectsUntypablePasswords() {
        #expect(PasswordKeystrokes.snapshots(for: "") == nil)
        #expect(PasswordKeystrokes.snapshots(for: "pässword") == nil)
    }
}
