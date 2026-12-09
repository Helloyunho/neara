//
//  GamepadAuthorizationTest.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct GamepadCapabilityTest {
    @Test func gamepadIsKnownAndRequestedByDefault() throws {
        #expect(SessionCapabilities.known.contains(.gamepad))
        #expect(SessionCapabilities.all.contains(.gamepad))
        try SessionCapabilities([.videoStreaming, .gamepad]).validate()
    }

    @Test func gamepadNeedsApprovalBeyondTheSavedGrant() throws {
        let decision = try PermissionCeiling.decide(
            requested: [.videoStreaming, .gamepad], savedGrant: [.videoStreaming, .touchInput])

        #expect(
            decision
                == .needsApproval(requested: [.videoStreaming, .gamepad], extra: [.gamepad]))
    }

    @Test func savedGrantAppliesWithoutPrompt() throws {
        let decision = try PermissionCeiling.decide(
            requested: [.videoStreaming, .gamepad], savedGrant: [.videoStreaming, .gamepad])

        #expect(decision == .apply([.videoStreaming, .gamepad]))
    }
}

@Suite struct GamepadAuthorizerTest {
    private let connectionID = UUID()
    private let pairingRequestID = UUID()

    private func makeAuthorizer(granting capabilities: SessionCapabilities) throws
        -> (SessionAuthorizer, SessionGrant)
    {
        var authorizer = SessionAuthorizer()
        try authorizer.activate(connectionID: connectionID, pairingRequestID: pairingRequestID)

        let request = SessionRequest(
            version: 1, requestID: UUID(), pairingRequestID: pairingRequestID,
            requestedCapabilities: capabilities)
        try authorizer.receive(request, on: connectionID)

        let grant = try authorizer.approve(
            requestID: request.requestID, on: connectionID, capabilities: capabilities)
        try authorizer.acknowledgeGrant(grant, on: connectionID)

        return (authorizer, grant)
    }

    private func snapshotMessage(sequence: UInt32 = 1, slot: UInt8 = 0) throws -> StreamMessage {
        StreamMessage(
            type: .gamepadInput, flags: [], sequenceNumber: sequence, timestamp: 0,
            payload: try #require(GamepadInput(slot: slot, buttons: .a).serialize()))
    }

    private func wrapped(_ message: StreamMessage, grant: SessionGrant) throws -> StreamMessage {
        try SessionMessageGate.wrapOutgoing(
            message, localRole: .client, connectionID: connectionID,
            authorizedConnectionID: connectionID, grant: grant)
    }

    @Test func hostAcceptsSnapshotsOnlyWhenGranted() throws {
        let (granted, grant) = try makeAuthorizer(granting: [.videoStreaming, .gamepad])
        let (denied, _) = try makeAuthorizer(granting: [.videoStreaming, .touchInput])
        let message = try wrapped(try snapshotMessage(), grant: grant)

        let accepted = try granted.authorizeIncoming(message, on: connectionID)
        #expect(GamepadInput.deserialize(accepted.payload)?.buttons == .a)

        #expect(throws: SessionAuthorizationError.permissionDenied) {
            _ = try denied.authorizeIncoming(message, on: connectionID)
        }
    }

    @Test func permitsReflectsTheGrant() throws {
        let (granted, grant) = try makeAuthorizer(granting: [.videoStreaming, .gamepad])
        let (denied, deniedGrant) = try makeAuthorizer(granting: [.videoStreaming, .touchInput])

        #expect(granted.permits(.gamepad, on: connectionID, sessionID: grant.sessionID))
        #expect(!denied.permits(.gamepad, on: connectionID, sessionID: deniedGrant.sessionID))
    }

    @Test func revokingThePermissionStopsAcceptingSnapshots() throws {
        let (initial, grant) = try makeAuthorizer(granting: [.videoStreaming, .gamepad])
        var authorizer = initial
        let inFlight = try wrapped(try snapshotMessage(), grant: grant)

        try authorizer.updateActiveCapabilities([.videoStreaming, .touchInput], on: connectionID)

        #expect(!authorizer.permits(.gamepad, on: connectionID, sessionID: grant.sessionID))
        #expect(throws: SessionAuthorizationError.permissionDenied) {
            _ = try authorizer.authorizeIncoming(inFlight, on: connectionID)
        }
    }

    @Test func clientCannotSendWithoutTheGrantAndHostCannotSendAtAll() throws {
        let (_, withGamepad) = try makeAuthorizer(granting: [.videoStreaming, .gamepad])
        let (_, without) = try makeAuthorizer(granting: [.videoStreaming, .touchInput])
        let message = try snapshotMessage()

        #expect(throws: SessionAuthorizationError.permissionDenied) {
            _ = try wrapped(message, grant: without)
        }

        #expect(throws: SessionAuthorizationError.invalidMessageDirection) {
            _ = try SessionMessageGate.wrapOutgoing(
                message, localRole: .host, connectionID: connectionID,
                authorizedConnectionID: connectionID, grant: withGamepad)
        }
    }

    @Test func rumbleGoesFromHostToClientOnlyWithTheGrant() throws {
        let (_, grant) = try makeAuthorizer(granting: [.videoStreaming, .gamepad])
        let (_, without) = try makeAuthorizer(granting: [.videoStreaming, .touchInput])
        let rumble = StreamMessage(
            type: .gamepadRumble, flags: [], sequenceNumber: 0, timestamp: 0,
            payload: try #require(GamepadRumble(slot: 0, leftMotor: 200).serialize()))

        let onTheWire = try SessionMessageGate.wrapOutgoing(
            rumble, localRole: .host, connectionID: connectionID,
            authorizedConnectionID: connectionID, grant: grant)
        let received = try SessionMessageGate.unwrapIncoming(
            onTheWire, localRole: .client, connectionID: connectionID,
            authorizedConnectionID: connectionID, grant: grant)
        #expect(GamepadRumble.deserialize(received.payload)?.leftMotor == 200)

        #expect(throws: SessionAuthorizationError.permissionDenied) {
            _ = try SessionMessageGate.wrapOutgoing(
                rumble, localRole: .host, connectionID: connectionID,
                authorizedConnectionID: connectionID, grant: without)
        }
        #expect(throws: SessionAuthorizationError.invalidMessageDirection) {
            _ = try wrapped(rumble, grant: grant)
        }
        #expect(MessageLane(.gamepadRumble) == .control)
    }

    @Test func gateRejectsMalformedAndWrongSizedSnapshots() throws {
        let (_, grant) = try makeAuthorizer(granting: [.videoStreaming, .gamepad])

        let wrongSize = StreamMessage(
            type: .gamepadInput, flags: [], sequenceNumber: 1, timestamp: 0,
            payload: Data(count: GamepadInput.payloadSize + 1))
        #expect(throws: SessionAuthorizationError.invalidPayloadSize) {
            _ = try wrapped(wrongSize, grant: grant)
        }

        // Right size, but slot 9 does not exist.
        var bytes = Array(try #require(GamepadInput(slot: 0).serialize()))
        bytes[0] = 9
        let badSlot = StreamMessage(
            type: .gamepadInput, flags: [], sequenceNumber: 1, timestamp: 0,
            payload: Data(bytes))
        #expect(throws: SessionAuthorizationError.invalidMessage) {
            _ = try wrapped(badSlot, grant: grant)
        }
    }
}
