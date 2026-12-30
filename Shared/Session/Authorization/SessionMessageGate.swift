//
//  SessionMessageGate.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

nonisolated struct SessionPayload: Equatable {
    static let headerSize = 16

    let sessionID: UUID
    let payload: Data

    static func deserialize(_ data: Data) throws -> Self {
        guard data.count >= headerSize else { throw SessionAuthorizationError.invalidMessage }

        let bytes = Array(data.prefix(headerSize))
        let uuid = UUID(
            uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
            ))

        return Self(sessionID: uuid, payload: Data(data.dropFirst(headerSize)))
    }

    func serialize() -> Data {
        var uuid = sessionID.uuid
        var data = Swift.withUnsafeBytes(of: &uuid) { Data($0) }
        data.append(payload)
        return data
    }
}

/// Remembers a session that just ended, for a short while.
///
/// Each kind of message travels on its own QUIC stream, so a touch or
/// a frame sent before the end acknowledgment can still arrive after
/// it. Such a message is checked against the ended session's grant and
/// dropped instead of being treated as a protocol error.
struct EndedSessionDrain {
    static let window: Duration = .seconds(2)

    let connectionID: UUID
    let grant: SessionGrant
    let localRole: DeviceRole
    let endedAt: ContinuousClock.Instant

    func drains(
        _ message: StreamMessage, on connectionID: UUID, now: ContinuousClock.Instant = .now
    ) -> Bool {
        guard now < endedAt + Self.window else { return false }

        return
            (try? SessionMessageGate.unwrapIncoming(
                message, localRole: localRole, connectionID: connectionID,
                authorizedConnectionID: self.connectionID, grant: grant)) != nil
    }
}

nonisolated enum SessionMessageGate {
    // MARK: - Private Methods

    private static func authorizedPolicy(
        for message: StreamMessage, localRole: DeviceRole, connectionID: UUID,
        authorizedConnectionID: UUID, grant: SessionGrant, outgoing: Bool
    ) throws -> SessionMessagePolicy {
        guard let policy = SessionMessagePolicy.policy(for: message.type),
            message.flags.isValid(for: message.type)
        else { throw SessionAuthorizationError.invalidMessage }

        guard connectionID == authorizedConnectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        let directionAllowed =
            outgoing ? policy.senderRole == localRole : policy.senderRole != localRole
        guard directionAllowed else { throw SessionAuthorizationError.invalidMessageDirection }

        try grant.grantedCapabilities.validate()

        guard grant.grantedCapabilities.contains(policy.requiredCapability) else {
            throw SessionAuthorizationError.permissionDenied
        }

        return policy
    }

    private static func validatePayload(
        _ payload: Data, type: MessageType, policy: SessionMessagePolicy
    ) throws {
        guard payload.count >= policy.minimumPayloadSize, payload.count <= policy.maximumPayloadSize
        else { throw SessionAuthorizationError.invalidPayloadSize }

        switch type {
        case .keyboardInput:
            guard KeyboardInput.deserialize(payload) != nil else {
                throw SessionAuthorizationError.invalidMessage
            }
        case .touchInput:
            guard TouchInput.deserialize(payload) != nil else {
                throw SessionAuthorizationError.invalidMessage
            }
        case .stylusInput:
            guard StylusInput.deserialize(payload) != nil else {
                throw SessionAuthorizationError.invalidMessage
            }
        case .mouseInput:
            guard MouseInput.deserialize(payload) != nil else {
                throw SessionAuthorizationError.invalidMessage
            }
        case .gamepadInput:
            guard GamepadInput.deserialize(payload) != nil else {
                throw SessionAuthorizationError.invalidMessage
            }
        case .gamepadRumble:
            guard GamepadRumble.deserialize(payload) != nil else {
                throw SessionAuthorizationError.invalidMessage
            }
        default:
            break
        }
    }

    // MARK: - Methods

    static func wrapOutgoing(
        _ message: StreamMessage, localRole: DeviceRole, connectionID: UUID,
        authorizedConnectionID: UUID, grant: SessionGrant
    ) throws -> StreamMessage {
        let policy = try authorizedPolicy(
            for: message, localRole: localRole, connectionID: connectionID,
            authorizedConnectionID: authorizedConnectionID, grant: grant, outgoing: true)

        try validatePayload(message.payload, type: message.type, policy: policy)

        let wrapped = SessionPayload(sessionID: grant.sessionID, payload: message.payload)

        return StreamMessage(
            type: message.type, flags: message.flags, sequenceNumber: message.sequenceNumber,
            timestamp: message.timestamp, payload: wrapped.serialize())
    }

    static func unwrapIncoming(
        _ message: StreamMessage, localRole: DeviceRole, connectionID: UUID,
        authorizedConnectionID: UUID, grant: SessionGrant
    ) throws -> StreamMessage {
        let policy = try authorizedPolicy(
            for: message, localRole: localRole, connectionID: connectionID,
            authorizedConnectionID: authorizedConnectionID, grant: grant, outgoing: false)

        let wrapped = try SessionPayload.deserialize(message.payload)

        guard wrapped.sessionID == grant.sessionID else {
            throw SessionAuthorizationError.sessionMismatch
        }

        try validatePayload(wrapped.payload, type: message.type, policy: policy)

        return StreamMessage(
            type: message.type, flags: message.flags, sequenceNumber: message.sequenceNumber,
            timestamp: message.timestamp, payload: wrapped.payload)
    }
}
