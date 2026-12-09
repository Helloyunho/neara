//
//  SessionAuthorizer.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

enum SessionAuthorizationState: Equatable {
    case unavailable

    case idle(connectionID: UUID, pairingRequestID: UUID)

    case awaitingApproval(connectionID: UUID, request: SessionRequest)

    case authorized(connectionID: UUID, grant: SessionGrant)

    case terminating(connectionID: UUID, grant: SessionGrant, termination: SessionEnd)

    case awaitingGrantAcknowledgment(connectionID: UUID, grant: SessionGrant)
}

struct SessionAuthorizer {
    // MARK: - Private Properties

    private static let maximumRequestsPerConnection = 4096

    // MARK: - Private Methods

    private mutating func rememberEnded(_ grant: SessionGrant, on connectionID: UUID) {
        endedSession = EndedSessionDrain(
            connectionID: connectionID, grant: grant, localRole: .host, endedAt: .now)
    }

    // MARK: - Properties

    private(set) var state: SessionAuthorizationState = .unavailable

    // MARK: - Private Properties

    private var seenRequestIDs: Set<UUID> = []
    private var endedSession: EndedSessionDrain?

    // MARK: - Methods

    mutating func activate(connectionID: UUID, pairingRequestID: UUID) throws {
        guard state == .unavailable else { throw SessionAuthorizationError.invalidState }

        seenRequestIDs.removeAll()

        state = .idle(connectionID: connectionID, pairingRequestID: pairingRequestID)
    }

    mutating func receive(_ request: SessionRequest, on connectionID: UUID) throws {
        guard case .idle(let expectedConnectionID, let pairingRequestID) = state else {
            throw SessionAuthorizationError.invalidState
        }

        guard connectionID == expectedConnectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        try request.validate(expectedPairingRequestID: pairingRequestID)

        guard !seenRequestIDs.contains(request.requestID) else {
            throw SessionAuthorizationError.replayedRequest
        }

        guard seenRequestIDs.count < Self.maximumRequestsPerConnection else {
            throw SessionAuthorizationError.requestLimitExceeded
        }

        seenRequestIDs.insert(request.requestID)

        state = .awaitingApproval(connectionID: connectionID, request: request)
    }

    mutating func approve(requestID: UUID, on connectionID: UUID, capabilities: SessionCapabilities)
        throws -> SessionGrant
    {
        guard case .awaitingApproval(let expectedConnectionID, let request) = state else {
            throw SessionAuthorizationError.invalidState
        }

        guard connectionID == expectedConnectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        guard requestID == request.requestID else {
            throw SessionAuthorizationError.requestMismatch
        }

        let grant = SessionGrant(
            version: 1, sessionID: UUID(), requestID: request.requestID,
            pairingRequestID: request.pairingRequestID, grantedCapabilities: capabilities)

        try grant.validate(against: request)

        state = .awaitingGrantAcknowledgment(connectionID: connectionID, grant: grant)

        return grant
    }

    mutating func decline(requestID: UUID, on connectionID: UUID) throws {
        guard case .awaitingApproval(let expectedConnectionID, let request) = state else {
            throw SessionAuthorizationError.invalidState
        }

        guard connectionID == expectedConnectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        guard requestID == request.requestID else {
            throw SessionAuthorizationError.requestMismatch
        }

        state = .idle(connectionID: connectionID, pairingRequestID: request.pairingRequestID)
    }

    func permits(_ capability: SessionCapabilities, on connectionID: UUID, sessionID: UUID) -> Bool
    {
        guard case .authorized(let expectedConnectionID, let grant) = state else { return false }

        guard connectionID == expectedConnectionID, sessionID == grant.sessionID else {
            return false
        }

        guard !capability.isEmpty, capability.rawValue & ~SessionCapabilities.known.rawValue == 0
        else { return false }

        return grant.grantedCapabilities.contains(capability)
    }

    mutating func endSession(sessionID: UUID, on connectionID: UUID) throws {
        guard case .authorized(let expectedConnectionID, let grant) = state else {
            throw SessionAuthorizationError.invalidState
        }

        guard connectionID == expectedConnectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        guard sessionID == grant.sessionID else { throw SessionAuthorizationError.requestMismatch }

        rememberEnded(grant, on: connectionID)

        state = .idle(connectionID: connectionID, pairingRequestID: grant.pairingRequestID)
    }

    mutating func invalidate() {
        state = .unavailable
        endedSession = nil

        seenRequestIDs.removeAll()
    }

    func authorizeOutgoing(_ message: StreamMessage, on connectionID: UUID) throws -> StreamMessage
    {
        guard case .authorized(let authorizedConnectionID, let grant) = state else {
            throw SessionAuthorizationError.permissionDenied
        }

        return try SessionMessageGate.wrapOutgoing(
            message, localRole: .host, connectionID: connectionID,
            authorizedConnectionID: authorizedConnectionID, grant: grant)
    }

    /// True when `message` is a straggler from the session
    /// that is currently ending on this connection: still
    /// validated against that session's grant, then dropped
    /// instead of tearing the connection down.
    func isDrainingEndedSession(
        _ message: StreamMessage, on connectionID: UUID, now: ContinuousClock.Instant = .now
    ) -> Bool {
        if let endedSession, endedSession.drains(message, on: connectionID, now: now) {
            return true
        }

        guard case .terminating(let terminatingConnectionID, let grant, _) = state else {
            return false
        }

        return
            (try? SessionMessageGate.unwrapIncoming(
                message, localRole: .host, connectionID: connectionID,
                authorizedConnectionID: terminatingConnectionID, grant: grant)) != nil
    }

    func authorizeIncoming(_ message: StreamMessage, on connectionID: UUID) throws -> StreamMessage
    {
        guard case .authorized(let authorizedConnectionID, let grant) = state else {
            throw SessionAuthorizationError.permissionDenied
        }

        return try SessionMessageGate.unwrapIncoming(
            message, localRole: .host, connectionID: connectionID,
            authorizedConnectionID: authorizedConnectionID, grant: grant)
    }

    mutating func beginTermination(on connectionID: UUID) throws -> SessionEnd {
        guard case .authorized(let expectedConnectionID, let grant) = state else {
            throw SessionAuthorizationError.invalidState
        }

        guard expectedConnectionID == connectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        let termination = SessionEnd(
            version: 1, sessionID: grant.sessionID, pairingRequestID: grant.pairingRequestID,
            terminationID: UUID(), reason: .userEnded)

        state = .terminating(connectionID: connectionID, grant: grant, termination: termination)

        return termination
    }

    mutating func finishTermination(_ acknowledgment: SessionEnd, on connectionID: UUID) throws {
        guard case .terminating(let expectedConnectionID, let grant, let termination) = state else {
            throw SessionAuthorizationError.invalidState
        }

        guard expectedConnectionID == connectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        try acknowledgment.validate(against: grant)

        guard acknowledgment == termination else { throw SessionAuthorizationError.requestMismatch }

        rememberEnded(grant, on: connectionID)

        state = .idle(connectionID: connectionID, pairingRequestID: grant.pairingRequestID)
    }

    mutating func acceptRemoteTermination(_ termination: SessionEnd, on connectionID: UUID) throws {
        switch state {
        case .authorized(let expectedConnectionID, let grant):
            guard connectionID == expectedConnectionID else {
                throw SessionAuthorizationError.connectionMismatch
            }

            try termination.validate(against: grant)

            rememberEnded(grant, on: connectionID)

            state = .idle(connectionID: connectionID, pairingRequestID: grant.pairingRequestID)

        case .terminating(let expectedConnectionID, let grant, _):
            guard connectionID == expectedConnectionID else {
                throw SessionAuthorizationError.connectionMismatch
            }

            try termination.validate(against: grant)

        // Preserve our own pending termination.
        // The caller will acknowledge the remote one.

        default: throw SessionAuthorizationError.invalidState
        }
    }

    mutating func acknowledgeGrant(_ acknowledgment: SessionGrant, on connectionID: UUID) throws {
        guard case .awaitingGrantAcknowledgment(let expectedConnectionID, let expectedGrant) = state
        else { throw SessionAuthorizationError.invalidState }

        guard connectionID == expectedConnectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        guard acknowledgment == expectedGrant else {
            throw SessionAuthorizationError.requestMismatch
        }

        state = .authorized(connectionID: connectionID, grant: expectedGrant)
    }

    mutating func updateActiveCapabilities(_ caps: SessionCapabilities, on connectionID: UUID)
        throws
    {
        guard case .authorized(let expectedConnectionID, let grant) = state else {
            throw SessionAuthorizationError.invalidState
        }

        guard connectionID == expectedConnectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        try caps.validate()

        let updatedGrant = SessionGrant(
            version: grant.version, sessionID: grant.sessionID, requestID: grant.requestID,
            pairingRequestID: grant.pairingRequestID, grantedCapabilities: caps)

        state = .authorized(connectionID: connectionID, grant: updatedGrant)
    }
}
