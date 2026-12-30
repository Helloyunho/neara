//
//  MacUnlockMessages.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation

/// A session control payload encoded as size-bounded JSON.
protocol BoundedJSONMessage: Codable {
    nonisolated static var maximumPayloadSize: Int { get }

    func validate() throws
}

extension BoundedJSONMessage {
    static func deserialize(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        let decoded = try JSONDecoder().decode(Self.self, from: data)
        try decoded.validate()
        return decoded
    }

    func serialize() throws -> Data {
        try validate()

        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= Self.maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}

enum MacUnlockOutcome: String, Codable, Equatable, Sendable {
    case unlocked
    /// The Mac user has not enabled unlocking, or no password is stored.
    case notAllowed
    case notLocked
    /// The challenge was never issued, already used, or older than its lifetime.
    case expired
    /// The signature did not verify, or a key was offered when one is already enrolled.
    case invalidProof
    /// Too many requests or failed proofs; try again later.
    case rateLimited
    /// The password could not be typed, or the Mac stayed locked afterwards.
    case typingFailed

    init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: rawValue) ?? .notAllowed
    }
}

/// Host to iPad: whether the Mac is locked and whether it can be unlocked.
struct MacUnlockStatus: BoundedJSONMessage, Equatable, Sendable {
    static let currentVersion: UInt8 = 1
    nonisolated static let maximumPayloadSize = 256

    let version: UInt8
    let isLocked: Bool
    /// Unlocking is switched on and a password is stored on the Mac.
    let isAvailable: Bool
    /// The Mac already holds this iPad's unlock key.
    let isEnrolled: Bool

    init(
        version: UInt8 = Self.currentVersion, isLocked: Bool, isAvailable: Bool, isEnrolled: Bool
    ) {
        self.version = version
        self.isLocked = isLocked
        self.isAvailable = isAvailable
        self.isEnrolled = isEnrolled
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }
    }
}

/// iPad to host: asks for a nonce to sign.
struct MacUnlockChallengeRequest: BoundedJSONMessage, Equatable, Sendable {
    static let currentVersion: UInt8 = 1
    nonisolated static let maximumPayloadSize = 256

    let version: UInt8
    let requestID: UUID

    init(version: UInt8 = Self.currentVersion, requestID: UUID) {
        self.version = version
        self.requestID = requestID
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }
    }
}

/// Host to iPad: a single-use nonce for the request with the same ID.
struct MacUnlockChallenge: BoundedJSONMessage, Equatable, Sendable {
    static let currentVersion: UInt8 = 1
    nonisolated static let maximumPayloadSize = 512
    static let nonceSize = 32

    let version: UInt8
    let requestID: UUID
    let nonce: Data
    let lifetimeSeconds: UInt8

    init(
        version: UInt8 = Self.currentVersion, requestID: UUID, nonce: Data, lifetimeSeconds: UInt8
    ) {
        self.version = version
        self.requestID = requestID
        self.nonce = nonce
        self.lifetimeSeconds = lifetimeSeconds
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }

        guard nonce.count == Self.nonceSize, lifetimeSeconds > 0 else {
            throw SessionAuthorizationError.invalidMessage
        }
    }
}

/// iPad to host: the Secure Enclave signature over the challenge.
struct MacUnlockProof: BoundedJSONMessage, Equatable, Sendable {
    static let currentVersion: UInt8 = 1
    nonisolated static let maximumPayloadSize = 1024
    static let maximumSignatureSize = 80
    static let publicKeySize = 65

    let version: UInt8
    let requestID: UUID
    let nonce: Data
    /// DER-encoded ECDSA P-256 signature.
    let signature: Data
    /// X9.63 public key, sent only with the first proof to enroll the iPad.
    let enrollmentPublicKey: Data?

    init(
        version: UInt8 = Self.currentVersion, requestID: UUID, nonce: Data, signature: Data,
        enrollmentPublicKey: Data? = nil
    ) {
        self.version = version
        self.requestID = requestID
        self.nonce = nonce
        self.signature = signature
        self.enrollmentPublicKey = enrollmentPublicKey
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }

        guard nonce.count == MacUnlockChallenge.nonceSize, !signature.isEmpty,
            signature.count <= Self.maximumSignatureSize
        else { throw SessionAuthorizationError.invalidMessage }

        if let enrollmentPublicKey {
            guard enrollmentPublicKey.count == Self.publicKeySize, enrollmentPublicKey.first == 0x04
            else { throw SessionAuthorizationError.invalidMessage }
        }
    }
}

/// Host to iPad: how the request ended.
struct MacUnlockResult: BoundedJSONMessage, Equatable, Sendable {
    static let currentVersion: UInt8 = 1
    nonisolated static let maximumPayloadSize = 256

    let version: UInt8
    let requestID: UUID
    let outcome: MacUnlockOutcome

    init(version: UInt8 = Self.currentVersion, requestID: UUID, outcome: MacUnlockOutcome) {
        self.version = version
        self.requestID = requestID
        self.outcome = outcome
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }
    }
}
