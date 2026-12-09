//
//  SessionAuthorizerTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct SessionAuthorizerTest {
    @Test func run() throws {
        var authorizer = SessionAuthorizer()

        let connectionID = UUID()
        let pairingRequestID = UUID()

        // Activate the trusted connection.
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

        // Grant video only.
        let grant = try authorizer.approve(
            requestID: request.requestID,
            on: connectionID,
            capabilities: [.videoStreaming]
        )

        #expect(
            !authorizer.permits(
                .videoStreaming,
                on: connectionID,
                sessionID: grant.sessionID
            )
        )

        try authorizer.acknowledgeGrant(
            grant,
            on: connectionID
        )

        #expect(
            authorizer.permits(
                .videoStreaming,
                on: connectionID,
                sessionID: grant.sessionID
            )
        )

        print("[Test] Video permission: PASS")

        #expect(
            !authorizer.permits(
                .touchInput,
                on: connectionID,
                sessionID: grant.sessionID
            )
        )

        print("[Test] Touch restriction: PASS")

        #expect(
            !authorizer.permits(
                .videoStreaming,
                on: UUID(),
                sessionID: grant.sessionID
            )
        )

        print("[Test] Wrong connection: PASS")

        #expect(
            !authorizer.permits(
                .videoStreaming,
                on: connectionID,
                sessionID: UUID()
            )
        )

        print("[Test] Wrong session: PASS")

        try authorizer.endSession(
            sessionID: grant.sessionID,
            on: connectionID
        )

        #expect(
            !authorizer.permits(
                .videoStreaming,
                on: connectionID,
                sessionID: grant.sessionID
            )
        )

        print("[Test] Session termination: PASS")

        authorizer.invalidate()

        #expect(authorizer.state == .unavailable)

        print("[Test] Invalidation: PASS")
    }

    @Test func testEscalation() throws {
        var authorizer = SessionAuthorizer()

        let connectionID = UUID()
        let pairingRequestID = UUID()

        try authorizer.activate(
            connectionID: connectionID,
            pairingRequestID: pairingRequestID
        )

        // The client requests video only.
        let request = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            requestedCapabilities: [.videoStreaming]
        )

        try authorizer.receive(
            request,
            on: connectionID
        )

        do {
            // Attempt to approve video AND touch.
            _ = try authorizer.approve(
                requestID: request.requestID,
                on: connectionID,
                capabilities: .all
            )

            Issue.record(
                "Capability escalation was accepted"
            )

        } catch SessionAuthorizationError.capabilityEscalation {
            print("[Test] Capability escalation: PASS")
        }

        #expect(
            authorizer.state
                == .awaitingApproval(
                    connectionID: connectionID,
                    request: request
                )
        )

        print("[Test] Failed approval preserves state: PASS")
    }

    enum TestError: Error {
        case failed(String)
    }

    @Test func testUpdateActiveCapabilities() throws {
        func check(
            _ condition: Bool,
            _ description: String
        ) throws {
            guard condition else {
                throw TestError.failed(description)
            }

            print("[SessionAuthorizer] PASS:", description)
        }

        var authorizer = SessionAuthorizer()
        let connectionID = UUID()
        let pairingRequestID = UUID()

        // MARK: - Outside .authorized throws invalidState

        do {
            try authorizer.updateActiveCapabilities(
                [.videoStreaming],
                on: connectionID
            )
            throw TestError.failed(
                "updateActiveCapabilities in .unavailable should throw"
            )
        } catch SessionAuthorizationError.invalidState {
            try check(
                true,
                "updateActiveCapabilities in .unavailable throws invalidState"
            )
        }

        try authorizer.activate(
            connectionID: connectionID,
            pairingRequestID: pairingRequestID
        )

        do {
            try authorizer.updateActiveCapabilities(
                [.videoStreaming],
                on: connectionID
            )
            throw TestError.failed(
                "updateActiveCapabilities in .idle should throw"
            )
        } catch SessionAuthorizationError.invalidState {
            try check(
                true,
                "updateActiveCapabilities in .idle throws invalidState"
            )
        }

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

        do {
            try authorizer.updateActiveCapabilities(
                [.videoStreaming],
                on: connectionID
            )
            throw TestError.failed(
                "updateActiveCapabilities in .awaitingApproval should throw"
            )
        } catch SessionAuthorizationError.invalidState {
            try check(
                true,
                "updateActiveCapabilities in .awaitingApproval throws invalidState"
            )
        }

        let grant = try authorizer.approve(
            requestID: request.requestID,
            on: connectionID,
            capabilities: .all
        )

        do {
            try authorizer.updateActiveCapabilities(
                [.videoStreaming],
                on: connectionID
            )
            throw TestError.failed(
                "updateActiveCapabilities in .awaitingGrantAcknowledgment should throw"
            )
        } catch SessionAuthorizationError.invalidState {
            try check(
                true,
                "updateActiveCapabilities in .awaitingGrantAcknowledgment throws invalidState"
            )
        }

        // MARK: - Authorized gate enforcement after update

        try authorizer.acknowledgeGrant(
            grant,
            on: connectionID
        )

        let audioFrame = StreamMessage(
            type: .audioFrame,
            flags: [],
            sequenceNumber: 1,
            timestamp: 1000,
            payload: Data([0x01, 0x02, 0x03, 0x04])
        )

        _ = try authorizer.authorizeOutgoing(
            audioFrame,
            on: connectionID
        )
        try check(
            true,
            "Audio frame allowed while .audioStreaming is active"
        )

        let withoutAudio: SessionCapabilities = [
            .videoStreaming,
            .touchInput,
            .keyboardInput,
        ]
        try authorizer.updateActiveCapabilities(
            withoutAudio,
            on: connectionID
        )

        guard
            case .authorized(
                let
                    updatedConnectionID,
                let
                    updatedGrant
            ) = authorizer.state
        else {
            throw TestError.failed(
                "Authorizer should remain .authorized after capability update"
            )
        }

        try check(
            updatedConnectionID == connectionID && updatedGrant.sessionID == grant.sessionID
                && updatedGrant.requestID == grant.requestID
                && updatedGrant.pairingRequestID == grant.pairingRequestID
                && updatedGrant.grantedCapabilities == withoutAudio,
            "updateActiveCapabilities preserves sessionID and updates grantedCapabilities"
        )

        try check(
            !authorizer.permits(
                .audioStreaming,
                on: connectionID,
                sessionID: grant.sessionID
            )
                && authorizer.permits(
                    .videoStreaming,
                    on: connectionID,
                    sessionID: grant.sessionID
                ),
            "permits reflects removed .audioStreaming immediately"
        )

        do {
            _ = try authorizer.authorizeOutgoing(
                audioFrame,
                on: connectionID
            )
            throw TestError.failed(
                "Audio frame should be rejected after removing .audioStreaming"
            )
        } catch SessionAuthorizationError.permissionDenied {
            try check(
                true,
                "Audio frame rejected by gate after removing .audioStreaming"
            )
        }

        // Re-enabling .audioStreaming restores gate access.
        try authorizer.updateActiveCapabilities(
            .all,
            on: connectionID
        )
        _ = try authorizer.authorizeOutgoing(
            audioFrame,
            on: connectionID
        )
        try check(
            true,
            "Audio frame allowed again after restoring .audioStreaming"
        )

        // Incoming touch message rejected after removing .touchInput.
        let touchMessage = StreamMessage(
            type: .touchInput,
            flags: [],
            sequenceNumber: 2,
            timestamp: 2000,
            payload: Data([
                0x01,
                0x00, 0x01,
                0x40, 0x00,
                0x20, 0x00,
            ])
        )
        let wrappedTouch = try SessionMessageGate.wrapOutgoing(
            touchMessage,
            localRole: .client,
            connectionID: connectionID,
            authorizedConnectionID: connectionID,
            grant: grant
        )

        _ = try authorizer.authorizeIncoming(
            wrappedTouch,
            on: connectionID
        )

        try authorizer.updateActiveCapabilities(
            [.videoStreaming],
            on: connectionID
        )

        do {
            _ = try authorizer.authorizeIncoming(
                wrappedTouch,
                on: connectionID
            )
            throw TestError.failed(
                "Incoming touch should be rejected after removing .touchInput"
            )
        } catch SessionAuthorizationError.permissionDenied {
            try check(
                true,
                "Incoming touch rejected by gate after removing .touchInput"
            )
        }

        // MARK: - Invalid capability sets and wrong connection

        let stateBeforeInvalid = authorizer.state

        do {
            try authorizer.updateActiveCapabilities(
                [.touchInput],
                on: connectionID
            )
            throw TestError.failed(
                "Removing .videoStreaming should throw"
            )
        } catch SessionAuthorizationError.invalidCapabilityCombination {
            try check(
                authorizer.state == stateBeforeInvalid,
                "Removing .videoStreaming throws invalidCapabilityCombination and preserves state"
            )
        }

        do {
            try authorizer.updateActiveCapabilities(
                [],
                on: connectionID
            )
            throw TestError.failed(
                "Empty capabilities should throw"
            )
        } catch SessionAuthorizationError.emptyCapabilities {
            try check(
                authorizer.state == stateBeforeInvalid,
                "Empty capabilities throws emptyCapabilities and preserves state"
            )
        }

        do {
            try authorizer.updateActiveCapabilities(
                SessionCapabilities(rawValue: 0x81),
                on: connectionID
            )
            throw TestError.failed(
                "Unknown capabilities should throw"
            )
        } catch SessionAuthorizationError.unknownCapabilities {
            try check(
                authorizer.state == stateBeforeInvalid,
                "Unknown capabilities throws unknownCapabilities and preserves state"
            )
        }

        do {
            try authorizer.updateActiveCapabilities(
                .all,
                on: UUID()
            )
            throw TestError.failed(
                "Wrong connectionID should throw"
            )
        } catch SessionAuthorizationError.connectionMismatch {
            try check(
                authorizer.state == stateBeforeInvalid,
                "Wrong connectionID throws connectionMismatch and preserves state"
            )
        }

        // MARK: - In .terminating throws invalidState

        _ = try authorizer.beginTermination(
            on: connectionID
        )

        do {
            try authorizer.updateActiveCapabilities(
                [.videoStreaming],
                on: connectionID
            )
            throw TestError.failed(
                "updateActiveCapabilities in .terminating should throw"
            )
        } catch SessionAuthorizationError.invalidState {
            try check(
                true,
                "updateActiveCapabilities in .terminating throws invalidState"
            )
        }
    }
}
