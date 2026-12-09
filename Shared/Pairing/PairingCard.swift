//
//  PairingCard.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

enum DeviceRole: String, Codable {
    case host
    case client
}

enum PairingCardError: Error {
    case payloadTooLarge
    case unsupportedVersion
    case invalidDeviceName
    case invalidFingerprint
    case invalidEndpoint
    case invalidRole
    case invalidFormat
    case invalidEncoding
}

struct PairingCard: Codable, Equatable {
    let version: UInt8
    let deviceID: UUID
    let deviceName: String
    let role: DeviceRole

    let certificateFingerprint: Data

    let host: String?
    let port: UInt16?
}

extension PairingCard {
    static func deserialize(_ data: Data) throws -> Self {
        guard data.count <= 4096 else { throw PairingCardError.payloadTooLarge }
        let card = try JSONDecoder().decode(Self.self, from: data)

        try card.validate()

        return card
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)
        return data
    }

    func validate() throws {
        guard version == 1 else { throw PairingCardError.unsupportedVersion }

        guard !deviceName.isEmpty, deviceName.utf8.count <= 128 else {
            throw PairingCardError.invalidDeviceName
        }

        guard certificateFingerprint.count == 32 else { throw PairingCardError.invalidFingerprint }

        switch role {
        case .host:
            guard let host, !host.isEmpty, host.utf8.count <= 255,
                !host.contains(where: { $0.isWhitespace || $0.isNewline }), let port, port != 0
            else { throw PairingCardError.invalidEndpoint }

        case .client: guard host == nil, port == nil else { throw PairingCardError.invalidEndpoint }
        }
    }
}

extension PairingCard {
    static let prefix = "neara:pair:v1:"

    static func fromPairingString(_ string: String) throws -> Self {
        guard string.utf8.count <= 5500 else { throw PairingCardError.payloadTooLarge }

        guard string.hasPrefix(prefix) else { throw PairingCardError.invalidFormat }

        let encoded = String(string.dropFirst(prefix.count))

        guard let data = Data(base64Encoded: encoded) else {
            throw PairingCardError.invalidEncoding
        }

        return try self.deserialize(data)
    }

    func pairingString() throws -> String {
        let data = try serialize()

        return PairingCard.prefix + data.base64EncodedString()
    }
}
