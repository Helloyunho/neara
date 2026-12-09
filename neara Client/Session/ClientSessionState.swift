//
//  ClientSessionState.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

enum ClientSessionState: Equatable {
    case unavailable

    case idle(connectionID: UUID, pairingRequestID: UUID)

    case awaitingApproval(connectionID: UUID, request: SessionRequest)

    case authorized(connectionID: UUID, grant: SessionGrant)

    case terminating(connectionID: UUID, grant: SessionGrant, termination: SessionEnd)

    case awaitingSessionReady(connectionID: UUID, grant: SessionGrant)
}

extension ClientSessionState {
    func authorizeOutgoing(_ message: StreamMessage, on connectionID: UUID) throws -> StreamMessage
    {
        guard case .authorized(let authorizedConnectionID, let grant) = self else {
            throw SessionAuthorizationError.permissionDenied
        }

        return try SessionMessageGate.wrapOutgoing(
            message, localRole: .client, connectionID: connectionID,
            authorizedConnectionID: authorizedConnectionID, grant: grant)
    }

    /// True when `message` is a straggler from the session
    /// that is currently ending on this connection: still
    /// validated against that session's grant, then dropped
    /// instead of tearing the connection down.
    func isDrainingEndedSession(_ message: StreamMessage, on connectionID: UUID) -> Bool {
        guard case .terminating(let terminatingConnectionID, let grant, _) = self else {
            return false
        }

        return
            (try? SessionMessageGate.unwrapIncoming(
                message, localRole: .client, connectionID: connectionID,
                authorizedConnectionID: terminatingConnectionID, grant: grant)) != nil
    }

    func authorizeIncoming(_ message: StreamMessage, on connectionID: UUID) throws -> StreamMessage
    {
        guard case .authorized(let authorizedConnectionID, let grant) = self else {
            throw SessionAuthorizationError.permissionDenied
        }

        return try SessionMessageGate.unwrapIncoming(
            message, localRole: .client, connectionID: connectionID,
            authorizedConnectionID: authorizedConnectionID, grant: grant)
    }

    mutating func updateActiveCapabilities(_ caps: SessionCapabilities, on connectionID: UUID)
        throws
    {
        guard case .authorized(let expectedConnectionID, let grant) = self else {
            throw SessionAuthorizationError.invalidState
        }

        guard connectionID == expectedConnectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        try caps.validate()

        let updatedGrant = SessionGrant(
            version: grant.version, sessionID: grant.sessionID, requestID: grant.requestID,
            pairingRequestID: grant.pairingRequestID, grantedCapabilities: caps)

        self = .authorized(connectionID: connectionID, grant: updatedGrant)
    }
}
