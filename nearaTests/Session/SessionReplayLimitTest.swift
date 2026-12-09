//
//  SessionReplayLimitTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct SessionReplayLimitTest {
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

        for _ in 0..<4096 {
            let request = SessionRequest(
                version: 1,
                requestID: UUID(),
                pairingRequestID: pairingRequestID,
                requestedCapabilities: .videoStreaming
            )

            try authorizer.receive(
                request,
                on: connectionID
            )

            try authorizer.decline(
                requestID: request.requestID,
                on: connectionID
            )
        }

        print("[ReplayTest] 4096 requests processed: PASS")

        let overflowRequest = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            requestedCapabilities: .videoStreaming
        )

        do {
            try authorizer.receive(
                overflowRequest,
                on: connectionID
            )

            Issue.record(
                "Replay history limit exceeded"
            )
        } catch SessionAuthorizationError.requestLimitExceeded {
            print("[ReplayTest] Request limit enforced: PASS")
        }

        authorizer.invalidate()

        let newConnectionID = UUID()

        try authorizer.activate(
            connectionID: newConnectionID,
            pairingRequestID: pairingRequestID
        )

        try authorizer.receive(
            overflowRequest,
            on: newConnectionID
        )

        print("[ReplayTest] New connection history reset: PASS")
    }
}
