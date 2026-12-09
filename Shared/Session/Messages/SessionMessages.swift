//
//  SessionMessages.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

struct SessionRequest: Codable, Equatable {
    let version: UInt8
    let requestID: UUID
    let pairingRequestID: UUID
    let requestedCapabilities: SessionCapabilities
}

extension SessionRequest {
    func validate(expectedPairingRequestID: UUID) throws {
        guard version == 1 else { throw SessionAuthorizationError.unsupportedVersion }
        guard pairingRequestID == expectedPairingRequestID else {
            throw SessionAuthorizationError.requestMismatch
        }

        try requestedCapabilities.validate()
    }
}

extension SessionRequest {
    static let maximumPayloadSize = 4096

    static func deserialize(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return try JSONDecoder().decode(Self.self, from: data)
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= Self.maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}

struct SessionGrant: Codable, Equatable {
    let version: UInt8
    let sessionID: UUID
    let requestID: UUID
    let pairingRequestID: UUID
    let grantedCapabilities: SessionCapabilities
}

extension SessionGrant {
    func validate(against request: SessionRequest) throws {
        guard version == 1 else { throw SessionAuthorizationError.unsupportedVersion }
        guard requestID == request.requestID, pairingRequestID == request.pairingRequestID else {
            throw SessionAuthorizationError.requestMismatch
        }

        try grantedCapabilities.validate()
        guard grantedCapabilities.isSubset(of: request.requestedCapabilities) else {
            throw SessionAuthorizationError.capabilityEscalation
        }
    }
}

extension SessionGrant {
    static let maximumPayloadSize = 4096

    static func deserialize(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return try JSONDecoder().decode(Self.self, from: data)
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= Self.maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}

enum SessionDenialReason: String, Codable {
    case declined
    case timedOut
    case busy
    case screenRecordingMissing

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        self = SessionDenialReason(rawValue: rawValue) ?? .declined
    }
}

struct SessionDenial: Codable, Equatable {
    let version: UInt8
    let requestID: UUID
    let pairingRequestID: UUID
    let reason: SessionDenialReason
    let busyDeviceName: String?

    init(
        version: UInt8, requestID: UUID, pairingRequestID: UUID, reason: SessionDenialReason,
        busyDeviceName: String? = nil
    ) {
        self.version = version
        self.requestID = requestID
        self.pairingRequestID = pairingRequestID
        self.reason = reason
        self.busyDeviceName = busyDeviceName
    }
}

extension SessionDenial {
    static func deserialize(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= 4096 else {
            throw SessionAuthorizationError.invalidMessage
        }

        return try JSONDecoder().decode(Self.self, from: data)
    }

    func validate(against request: SessionRequest) throws {
        guard version == 1 else { throw SessionAuthorizationError.unsupportedVersion }
        guard requestID == request.requestID, pairingRequestID == request.pairingRequestID else {
            throw SessionAuthorizationError.requestMismatch
        }
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= 4096 else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}

enum SessionEndReason: String, Codable { case userEnded }

struct SessionEnd: Codable, Equatable {
    let version: UInt8
    let sessionID: UUID
    let pairingRequestID: UUID
    let terminationID: UUID
    let reason: SessionEndReason
}

extension SessionEnd {
    static func deserialize(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= 4096 else {
            throw SessionAuthorizationError.invalidMessage
        }

        return try JSONDecoder().decode(Self.self, from: data)
    }

    func validate(against grant: SessionGrant) throws {
        guard version == 1 else { throw SessionAuthorizationError.unsupportedVersion }
        guard sessionID == grant.sessionID else { throw SessionAuthorizationError.sessionMismatch }
        guard pairingRequestID == grant.pairingRequestID else {
            throw SessionAuthorizationError.requestMismatch
        }
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= 4096 else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}
