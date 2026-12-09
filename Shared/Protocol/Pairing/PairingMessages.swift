//
//  PairingMessages.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

struct PairingRequest: Codable {
    let version: UInt8
    let invitationID: UUID
    let requestID: UUID
    let secret: Data
    let clientCard: PairingCard
}

extension PairingRequest {
    func validate() throws {
        guard version == 1 else { throw PairingCardError.unsupportedVersion }

        guard secret.count == 32 else { throw PairingRequestError.invalidSecret }

        guard clientCard.role == .client else { throw PairingCardError.invalidRole }

        try clientCard.validate()
    }
}

enum PairingRequestError: Error {
    case invalidSecret
    case payloadTooLarge
}

enum PairingDecision: String, Codable {
    case approved
    case rejected
}

struct PairingResponse: Codable, Equatable {
    let version: UInt8

    let invitationID: UUID
    let requestID: UUID

    let clientFingerprint: Data

    let decision: PairingDecision
}

struct PairingFinalization: Codable, Equatable {
    let version: UInt8

    let requestID: UUID

    let hostFingerprint: Data
    let clientFingerprint: Data
}

extension PairingFinalization {
    func validate() throws {
        guard version == 1, hostFingerprint.count == 32, clientFingerprint.count == 32 else {
            throw PairingFinalizationError.invalidMessage
        }
    }
}

enum PairingFinalizationError: Error {
    case invalidMessage
    case unexpectedMessage
    case identityMismatch
    case invalidState
}
