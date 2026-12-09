//
//  MacUnlockAuthorizer.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import CryptoKit
import Foundation

/// Per-device state for the unlock handshake: issues single-use
/// challenges and decides whether a proof earns an unlock.
///
/// Pure value logic. It does not know about the lock screen, the
/// password or the keyboard; the caller acts only on `.accepted`.
struct MacUnlockAuthorizer {
    // MARK: - Types

    enum ChallengeDecision: Equatable {
        case issued(MacUnlockChallenge)
        case rejected(MacUnlockOutcome)
    }

    enum ProofVerdict: Equatable {
        /// `newPublicKey` is set when this proof enrolled the device.
        case accepted(newPublicKey: Data?)
        case rejected(MacUnlockOutcome)
    }

    private struct PendingChallenge {
        let requestID: UUID
        let nonce: Data
        let issuedAt: ContinuousClock.Instant
    }

    // MARK: - Properties

    static let challengeLifetime: Duration = .seconds(30)
    static let minimumChallengeInterval: Duration = .seconds(1)
    static let maximumFailedProofs = 3
    static let lockoutDuration: Duration = .seconds(60)
    static let maximumRequestsPerSession = 256

    // MARK: - Private Properties

    private var seenRequestIDs: Set<UUID> = []
    private var pending: PendingChallenge?
    private var lastChallengeAt: ContinuousClock.Instant?
    private var failedProofs = 0
    private var lockedOutUntil: ContinuousClock.Instant?

    // MARK: - Private Methods

    private func isLockedOut(at now: ContinuousClock.Instant) -> Bool {
        guard let lockedOutUntil else { return false }

        return now < lockedOutUntil
    }

    private mutating func recordFailure(at now: ContinuousClock.Instant) {
        failedProofs += 1

        guard failedProofs >= Self.maximumFailedProofs else { return }

        failedProofs = 0
        lockedOutUntil = now + Self.lockoutDuration
    }

    // MARK: - Methods

    /// Starts a new session's request history. Failed-proof lockout and
    /// the challenge rate limit are kept, so reconnecting never clears them.
    mutating func beginSession() {
        seenRequestIDs.removeAll()
        pending = nil
    }

    /// Throws for protocol violations (a reused or flooded request ID);
    /// answers expected refusals with `.rejected`. A `refusal` the caller
    /// already knows (unlocking not allowed, Mac not locked) is returned
    /// after the request has been counted, so refused requests still
    /// count against the replay and flood limits.
    mutating func issueChallenge(
        for request: MacUnlockChallengeRequest, refusal: MacUnlockOutcome? = nil,
        now: ContinuousClock.Instant = .now,
        nonce: Data = Data(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    ) throws -> ChallengeDecision {
        guard !seenRequestIDs.contains(request.requestID) else {
            throw SessionAuthorizationError.replayedRequest
        }

        guard seenRequestIDs.count < Self.maximumRequestsPerSession else {
            throw SessionAuthorizationError.requestLimitExceeded
        }

        seenRequestIDs.insert(request.requestID)

        if let refusal { return .rejected(refusal) }

        if isLockedOut(at: now) { return .rejected(.rateLimited) }

        if let lastChallengeAt, now < lastChallengeAt + Self.minimumChallengeInterval {
            return .rejected(.rateLimited)
        }

        lastChallengeAt = now

        let challenge = MacUnlockChallenge(
            requestID: request.requestID, nonce: nonce,
            lifetimeSeconds: UInt8(Self.challengeLifetime.components.seconds))

        try challenge.validate()

        pending = PendingChallenge(requestID: request.requestID, nonce: nonce, issuedAt: now)

        return .issued(challenge)
    }

    /// The outstanding challenge is consumed whatever the verdict, so a
    /// failed or replayed proof can never be retried against the same nonce.
    mutating func verify(
        _ proof: MacUnlockProof, sessionID: UUID, clientFingerprint: Data, hostFingerprint: Data,
        enrolledPublicKey: Data?, now: ContinuousClock.Instant = .now
    ) -> ProofVerdict {
        let challenge = pending
        pending = nil

        if isLockedOut(at: now) { return .rejected(.rateLimited) }

        guard let challenge, challenge.requestID == proof.requestID,
            now < challenge.issuedAt + Self.challengeLifetime
        else { return .rejected(.expired) }

        guard challenge.nonce == proof.nonce else {
            recordFailure(at: now)
            return .rejected(.invalidProof)
        }

        // A key may only be offered by a device that has not enrolled yet;
        // replacing an enrolled key is the Mac user's decision.
        let verificationKey: Data
        switch (enrolledPublicKey, proof.enrollmentPublicKey) {
        case (let enrolled?, nil): verificationKey = enrolled
        case (nil, let offered?): verificationKey = offered
        default:
            recordFailure(at: now)
            return .rejected(.invalidProof)
        }

        let payload = MacUnlockSignature.signedPayload(
            sessionID: sessionID, clientFingerprint: clientFingerprint,
            hostFingerprint: hostFingerprint, nonce: challenge.nonce)

        guard
            MacUnlockSignature.verify(
                signature: proof.signature, payload: payload, publicKey: verificationKey)
        else {
            recordFailure(at: now)
            return .rejected(.invalidProof)
        }

        failedProofs = 0

        return .accepted(newPublicKey: enrolledPublicKey == nil ? verificationKey : nil)
    }
}
