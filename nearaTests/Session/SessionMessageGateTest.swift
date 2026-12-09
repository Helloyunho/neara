//
//  SessionMessageGateTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct SessionMessageGateTest {
    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        var authorizer = SessionAuthorizer()

        let connectionID = UUID()
        let pairingRequestID = UUID()

        try authorizer.activate(
            connectionID: connectionID,
            pairingRequestID: pairingRequestID
        )

        let request = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            requestedCapabilities: .all
        )

        try authorizer.receive(
            request,
            on: connectionID
        )

        let grant = try authorizer.approve(
            requestID: request.requestID,
            on: connectionID,
            capabilities: .all
        )

        try authorizer.acknowledgeGrant(
            grant,
            on: connectionID
        )

        let original = StreamMessage(
            type: .touchInput,
            flags: [],
            sequenceNumber: 42,
            timestamp: 1000,
            payload: Data([
                0x01,
                0x00, 0x01,
                0x40, 0x00,
                0x20, 0x00,
            ])
        )

        let wrapped =
            try SessionMessageGate.wrapOutgoing(
                original,
                localRole: .client,
                connectionID: connectionID,
                authorizedConnectionID: connectionID,
                grant: grant
            )

        #expect(
            wrapped.payload.count == original.payload.count + 16
        )

        print("[Test] Session framing: PASS")

        let unwrapped =
            try authorizer.authorizeIncoming(
                wrapped,
                on: connectionID
            )

        #expect(unwrapped.payload == original.payload)

        #expect(
            unwrapped.sequenceNumber == original.sequenceNumber
        )

        #expect(
            unwrapped.timestamp == original.timestamp
        )

        #expect(unwrapped.type == original.type)
        #expect(unwrapped.flags == original.flags)

        print("[Test] Session roundtrip: PASS")

        do {
            _ = try authorizer.authorizeIncoming(
                wrapped,
                on: UUID()
            )

            Issue.record("Wrong connection accepted")

        } catch SessionAuthorizationError.connectionMismatch {
            print("[Test] Wrong connection: PASS")
        }

        let wrongSession = StreamMessage(
            type: wrapped.type,
            flags: wrapped.flags,
            sequenceNumber: wrapped.sequenceNumber,
            timestamp: wrapped.timestamp,
            payload: SessionPayload(
                sessionID: UUID(),
                payload: original.payload
            ).serialize()
        )

        do {
            _ = try authorizer.authorizeIncoming(
                wrongSession,
                on: connectionID
            )

            Issue.record("Wrong session accepted")

        } catch SessionAuthorizationError.sessionMismatch {
            print("[Test] Wrong session: PASS")
        }

        do {
            _ = try authorizer.authorizeOutgoing(
                original,
                on: connectionID
            )

            Issue.record("Host touch message accepted")

        } catch SessionAuthorizationError.invalidMessageDirection {
            print("[Test] Wrong direction: PASS")
        }

        let malformed = StreamMessage(
            type: .touchInput,
            flags: [],
            sequenceNumber: 43,
            timestamp: 1001,
            payload: Data(repeating: 0, count: 15)
        )

        do {
            _ = try authorizer.authorizeIncoming(
                malformed,
                on: connectionID
            )

            Issue.record("Truncated UUID accepted")

        } catch SessionAuthorizationError.invalidMessage {
            print("[Test] Malformed framing: PASS")
        }

        let oversized = StreamMessage(
            type: .touchInput,
            flags: [],
            sequenceNumber: 44,
            timestamp: 1002,
            payload: SessionPayload(
                sessionID: grant.sessionID,
                payload: Data(
                    repeating: 0,
                    count: TouchInput.maximumPayloadSize + 1
                )
            ).serialize()
        )

        do {
            _ = try authorizer.authorizeIncoming(
                oversized,
                on: connectionID
            )

            Issue.record("Oversized touch accepted")

        } catch SessionAuthorizationError.invalidPayloadSize {
            print("[Test] Oversized payload: PASS")
        }

        try authorizer.endSession(
            sessionID: grant.sessionID,
            on: connectionID
        )

        let secondRequest = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            requestedCapabilities: .all
        )

        try authorizer.receive(
            secondRequest,
            on: connectionID
        )

        let viewOnlyGrant = try authorizer.approve(
            requestID: secondRequest.requestID,
            on: connectionID,
            capabilities: [.videoStreaming]
        )

        try authorizer.acknowledgeGrant(
            viewOnlyGrant,
            on: connectionID
        )

        #expect(
            authorizer.permits(
                .videoStreaming,
                on: connectionID,
                sessionID: viewOnlyGrant.sessionID
            )
        )

        #expect(
            !authorizer.permits(
                .touchInput,
                on: connectionID,
                sessionID: viewOnlyGrant.sessionID
            )
        )

        let unauthorizedTouch = StreamMessage(
            type: .touchInput,
            flags: [],
            sequenceNumber: 45,
            timestamp: 1003,
            payload: SessionPayload(
                sessionID: viewOnlyGrant.sessionID,
                payload: original.payload
            ).serialize()
        )

        do {
            _ = try authorizer.authorizeIncoming(
                unauthorizedTouch,
                on: connectionID
            )

            Issue.record("View-only touch accepted")

        } catch SessionAuthorizationError.permissionDenied {
            print("[Test] View-only touch restriction: PASS")
        }

        try authorizer.endSession(
            sessionID: viewOnlyGrant.sessionID,
            on: connectionID
        )

        let thirdRequest = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            requestedCapabilities: .all
        )

        try authorizer.receive(
            thirdRequest,
            on: connectionID
        )

        let thirdGrant = try authorizer.approve(
            requestID: thirdRequest.requestID,
            on: connectionID,
            capabilities: .all
        )

        // Complete the authorization handshake.
        try authorizer.acknowledgeGrant(
            thirdGrant,
            on: connectionID
        )

        // Verify the replacement session is authorized.
        #expect(
            authorizer.permits(
                .all,
                on: connectionID,
                sessionID: thirdGrant.sessionID
            )
        )

        #expect(
            thirdGrant.sessionID != viewOnlyGrant.sessionID
        )

        do {
            _ = try authorizer.authorizeIncoming(
                wrapped,
                on: connectionID
            )

            Issue.record("Old session message accepted")

        } catch SessionAuthorizationError.sessionMismatch {
            print("[Test] Old session isolation: PASS")
        }

        authorizer.invalidate()

        do {
            _ = try authorizer.authorizeIncoming(
                wrapped,
                on: connectionID
            )

            Issue.record("Unauthorized message accepted")

        } catch SessionAuthorizationError.permissionDenied {
            print("[Test] Authorization invalidation: PASS")
        }
    }
}
