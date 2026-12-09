//
//  SimultaneousTerminationTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct SimultaneousTerminationTest {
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

        // Host initiates termination.

        let hostEnd = try authorizer.beginTermination(
            on: connectionID
        )

        #expect(
            !authorizer.permits(
                .touchInput,
                on: connectionID,
                sessionID: grant.sessionID
            )
        )

        print("[TerminationTest] Local permissions revoked: PASS")

        // Client independently initiates termination.

        let clientEnd = SessionEnd(
            version: 1,
            sessionID: grant.sessionID,
            pairingRequestID: pairingRequestID,
            terminationID: UUID(),
            reason: .userEnded
        )

        // Client's request crosses the host's request.

        try authorizer.acceptRemoteTermination(
            clientEnd,
            on: connectionID
        )

        guard
            case .terminating(
                _,
                _,
                let
                    pending
            ) = authorizer.state
        else {
            Issue.record(
                "Local termination state was lost"
            )
            return
        }

        #expect(pending == hostEnd)

        print("[TerminationTest] Crossed termination preserved: PASS")

        // An acknowledgment of the client's request
        // cannot complete the host's own request.

        do {
            try authorizer.finishTermination(
                clientEnd,
                on: connectionID
            )

            Issue.record(
                "Incorrect termination ACK accepted"
            )
        } catch SessionAuthorizationError.requestMismatch {
            print("[TerminationTest] Incorrect ACK rejected: PASS")
        }

        // Correct acknowledgment arrives.

        try authorizer.finishTermination(
            hostEnd,
            on: connectionID
        )

        guard
            case .idle(
                let
                    finalConnectionID,
                let
                    finalPairingRequestID
            ) = authorizer.state
        else {
            Issue.record(
                "Termination did not return to idle"
            )
            return
        }

        #expect(finalConnectionID == connectionID)

        #expect(
            finalPairingRequestID == pairingRequestID
        )

        print("[TerminationTest] Correct ACK returns to idle: PASS")

        // Duplicate ACK cannot restore permissions.

        do {
            try authorizer.finishTermination(
                hostEnd,
                on: connectionID
            )

            Issue.record(
                "Duplicate termination ACK accepted"
            )
        } catch SessionAuthorizationError.invalidState {
            print("[TerminationTest] Duplicate ACK rejected: PASS")
        }
    }
}
