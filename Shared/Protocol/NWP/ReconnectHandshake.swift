//
//  ReconnectHandshake.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

enum ReconnectError: Error {
    case invalidMessage
    case missingTrustedPeer
    case identityMismatch
    case trustRelationshipMismatch
    case invalidState
}

struct ReconnectHandshake: Codable, Equatable, Sendable {
    let version: UInt8
    let pairingRequestID: UUID
    let connectionNonce: Data
    let hostFingerprint: Data
    let clientFingerprint: Data
    let buildInfo: NearaBuildInfo?

    init(
        version: UInt8, pairingRequestID: UUID, connectionNonce: Data, hostFingerprint: Data,
        clientFingerprint: Data, buildInfo: NearaBuildInfo? = nil
    ) {
        self.version = version
        self.pairingRequestID = pairingRequestID
        self.connectionNonce = connectionNonce
        self.hostFingerprint = hostFingerprint
        self.clientFingerprint = clientFingerprint
        self.buildInfo = buildInfo
    }
}

extension ReconnectHandshake {
    static let maximumPayloadSize = 4096

    static func decode(_ payload: Data) throws -> Self {
        guard !payload.isEmpty, payload.count <= maximumPayloadSize else {
            throw ReconnectError.invalidMessage
        }

        let handshake = try JSONDecoder().decode(Self.self, from: payload)

        try handshake.validate()

        return handshake
    }

    func validate() throws {
        guard version == 1, connectionNonce.count == 32, hostFingerprint.count == 32,
            clientFingerprint.count == 32, hostFingerprint != clientFingerprint
        else { throw ReconnectError.invalidMessage }
    }

    func matchesIdentity(of other: ReconnectHandshake) -> Bool {
        version == other.version && pairingRequestID == other.pairingRequestID
            && connectionNonce == other.connectionNonce && hostFingerprint == other.hostFingerprint
            && clientFingerprint == other.clientFingerprint
    }
}
