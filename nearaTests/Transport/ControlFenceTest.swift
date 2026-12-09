//
//  ControlFenceTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct ControlFenceTest {
    @Test func run() {
        Self.runSuite()
    }

    private static func runSuite() {
        let fence = SessionFence()

        let connectionID = UUID()

        let generation = fence.beginTransport()

        let beforeAuthentication =
            fence.performIfAuthenticated(
                connectionID: connectionID
            ) {
                Issue.record(
                    "Unauthenticated control submission"
                )
            }

        #expect(!beforeAuthentication)

        print("[ControlFence] Pre-auth submission blocked: PASS")

        #expect(
            fence.bindConnection(
                connectionID,
                generation: generation
            )
        )

        let authenticated =
            fence.performIfAuthenticated(
                connectionID: connectionID
            ) {}

        #expect(authenticated)

        print("[ControlFence] Authenticated control accepted: PASS")

        let context = SessionContext(
            connectionID: connectionID,
            sessionID: UUID()
        )

        #expect(fence.activate(context))

        fence.revoke(context)

        let afterSessionEnd =
            fence.performIfAuthenticated(
                connectionID: connectionID
            ) {}

        #expect(afterSessionEnd)

        print("[ControlFence] Session end preserves control access: PASS")

        fence.closeTransport(
            generation: generation
        )

        let afterDisconnect =
            fence.performIfAuthenticated(
                connectionID: connectionID
            ) {
                Issue.record(
                    "Closed connection submitted data"
                )
            }

        #expect(!afterDisconnect)

        print("[ControlFence] Disconnected control blocked: PASS")

        let newGeneration = fence.beginTransport()
        let newConnectionID = UUID()

        #expect(
            fence.bindConnection(
                newConnectionID,
                generation: newGeneration
            )
        )

        let staleControl =
            fence.performIfAuthenticated(
                connectionID: connectionID
            ) {
                Issue.record(
                    "Old connection submitted data"
                )
            }

        #expect(!staleControl)

        print("[ControlFence] Stale connection isolated: PASS")
    }
}
