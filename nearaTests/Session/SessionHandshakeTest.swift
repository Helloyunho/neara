//
//  SessionHandshakeTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct SessionHandshakeTest {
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

        #expect(
            !authorizer.permits(
                .videoStreaming,
                on: connectionID,
                sessionID: grant.sessionID
            )
        )

        #expect(
            !authorizer.permits(
                .touchInput,
                on: connectionID,
                sessionID: grant.sessionID
            )
        )

        print("[Test] Unacknowledged permissions locked: PASS")

        let video = StreamMessage(
            type: .videoFrame,
            flags: [],
            sequenceNumber: 0,
            timestamp: 0,
            payload: Data([0x01])
        )

        do {
            _ = try authorizer.authorizeOutgoing(
                video,
                on: connectionID
            )

            Issue.record(
                "Video accepted before acknowledgment"
            )
        } catch SessionAuthorizationError.permissionDenied {
            print("[Test] Premature video rejected: PASS")
        }

        let incorrectGrant = SessionGrant(
            version: grant.version,
            sessionID: UUID(),
            requestID: grant.requestID,
            pairingRequestID: grant.pairingRequestID,
            grantedCapabilities: grant.grantedCapabilities
        )

        do {
            try authorizer.acknowledgeGrant(
                incorrectGrant,
                on: connectionID
            )

            Issue.record(
                "Incorrect acknowledgment accepted"
            )
        } catch SessionAuthorizationError.requestMismatch {
            print("[Test] Incorrect acknowledgment rejected: PASS")
        }

        guard
            case .awaitingGrantAcknowledgment =
                authorizer.state
        else {
            Issue.record(
                "Invalid acknowledgment changed state"
            )
            return
        }

        print("[Test] Pending grant preserved: PASS")

        do {
            try authorizer.acknowledgeGrant(
                grant,
                on: UUID()
            )

            Issue.record(
                "Wrong connection acknowledgment accepted"
            )
        } catch SessionAuthorizationError.connectionMismatch {
            print("[Test] Wrong connection ACK rejected: PASS")
        }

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

        #expect(
            authorizer.permits(
                .touchInput,
                on: connectionID,
                sessionID: grant.sessionID
            )
        )

        print("[Test] Correct acknowledgment activates grant: PASS")

        do {
            try authorizer.acknowledgeGrant(
                grant,
                on: connectionID
            )

            Issue.record(
                "Duplicate acknowledgment accepted"
            )
        } catch SessionAuthorizationError.invalidState {
            print("[Test] Duplicate acknowledgment rejected: PASS")
        }

        try authorizer.endSession(
            sessionID: grant.sessionID,
            on: connectionID
        )

        do {
            try authorizer.receive(
                request,
                on: connectionID
            )

            Issue.record(
                "Previously approved request replayed"
            )
        } catch SessionAuthorizationError.replayedRequest {
            print("[Test] Approved request replay rejected: PASS")
        }

        let declinedRequest = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            requestedCapabilities: .all
        )

        try authorizer.receive(
            declinedRequest,
            on: connectionID
        )

        try authorizer.decline(
            requestID: declinedRequest.requestID,
            on: connectionID
        )

        do {
            try authorizer.receive(
                declinedRequest,
                on: connectionID
            )

            Issue.record(
                "Previously declined request replayed"
            )
        } catch SessionAuthorizationError.replayedRequest {
            print("[Test] Declined request replay rejected: PASS")
        }

        authorizer.invalidate()

        do {
            try authorizer.acknowledgeGrant(
                grant,
                on: connectionID
            )

            Issue.record(
                "Disconnected session restored"
            )
        } catch SessionAuthorizationError.invalidState {
            print("[Test] Stale acknowledgment rejected: PASS")
        }
    }
}
