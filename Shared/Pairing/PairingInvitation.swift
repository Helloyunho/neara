//
//  PairingInvitation.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

enum PairingInvitationError: Error {
    case payloadTooLarge
    case unsupportedVersion
    case invalidSecret
    case invalidEndpoint
    case invalidRole
    case invalidFormat
    case invalidEncoding
    case expired
}

struct PairingInvitation: Codable, Equatable {
    let version: UInt8
    let invitationID: UUID

    let hostCard: PairingCard
    let pairingPort: UInt16

    let secret: Data
    let expiresAt: Date
}

extension PairingInvitation {
    static let prefix = "neara:invite:v1:"

    static func fromPairingString(_ string: String) throws -> Self {
        guard string.utf8.count <= 12000 else { throw PairingInvitationError.payloadTooLarge }
        guard string.hasPrefix(prefix) else { throw PairingInvitationError.invalidFormat }

        let encoded = String(string.dropFirst(prefix.count))

        guard let data = Data(base64Encoded: encoded) else {
            throw PairingInvitationError.invalidEncoding
        }

        let invitation = try JSONDecoder().decode(self, from: data)

        try invitation.validate()

        return invitation
    }

    func pairingString() throws -> String {
        let data = try JSONEncoder().encode(self)

        return PairingInvitation.prefix + data.base64EncodedString()
    }

    func validate() throws {
        guard version == 1 else { throw PairingInvitationError.unsupportedVersion }

        try hostCard.validate()

        guard hostCard.role == .host else { throw PairingInvitationError.invalidRole }

        guard pairingPort != 0 else { throw PairingInvitationError.invalidEndpoint }

        guard secret.count == 32 else { throw PairingInvitationError.invalidSecret }

        guard expiresAt.timeIntervalSince1970.isFinite, expiresAt > Date.now else {
            throw PairingInvitationError.expired
        }
    }
}
