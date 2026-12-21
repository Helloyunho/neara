//
//  SessionFenceTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct SessionFenceTest {
    @Test func run() {
        Self.runSuite()
    }

    private static func runSuite() {
        let fence = SessionFence()

        let connectionID = UUID()

        let generation = fence.beginTransport()

        #expect(
            fence.bindConnection(
                connectionID,
                generation: generation
            )
        )

        let sessionA = SessionContext(
            connectionID: connectionID,
            sessionID: UUID()
        )

        let sessionB = SessionContext(
            connectionID: connectionID,
            sessionID: UUID()
        )

        let activatedA = fence.activate(sessionA)

        #expect(activatedA)
        #expect(fence.isActive(sessionA))

        let replacementAccepted =
            fence.activate(sessionB)

        #expect(!replacementAccepted)

        var executions = 0

        let accepted = fence.performIfActive(
            sessionA
        ) {
            executions += 1
        }

        #expect(accepted)
        #expect(executions == 1)

        fence.revoke(sessionA)

        let revokedAccepted = fence.performIfActive(
            sessionA
        ) {
            executions += 1
        }

        #expect(!revokedAccepted)
        #expect(executions == 1)

        let activatedB = fence.activate(sessionB)

        #expect(activatedB)

        let staleAccepted = fence.performIfActive(
            sessionA
        ) {
            executions += 1
        }

        #expect(!staleAccepted)
        #expect(executions == 1)

        fence.revoke(sessionA)

        #expect(fence.isActive(sessionB))

        fence.revokeAll()

        #expect(!fence.isActive(sessionB))
    }
}
