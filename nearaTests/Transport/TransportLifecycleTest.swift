//
//  TransportLifecycleTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct TransportLifecycleTest {
    @Test func run() {
        Self.runSuite()
    }

    private static func runSuite() {
        let fence = SessionFence()

        let connectionA = UUID()

        let sessionA = SessionContext(
            connectionID: connectionA,
            sessionID: UUID()
        )

        // No authenticated transport.

        #expect(!fence.activate(sessionA))

        // Transport started, but not authenticated.

        let generationA = fence.beginTransport()

        #expect(!fence.activate(sessionA))

        // Bind authenticated connection.

        #expect(
            fence.bindConnection(
                connectionA,
                generation: generationA
            )
        )

        #expect(fence.activate(sessionA))

        // Disconnect immediately revokes access.

        fence.closeTransport(
            generation: generationA
        )

        #expect(!fence.isActive(sessionA))
        #expect(!fence.activate(sessionA))

        // Stale authentication callback.

        #expect(
            !fence.bindConnection(
                connectionA,
                generation: generationA
            )
        )

        // Start an independent transport.

        let generationB = fence.beginTransport()

        let connectionB = UUID()

        let sessionB = SessionContext(
            connectionID: connectionB,
            sessionID: UUID()
        )

        #expect(generationA != generationB)

        #expect(
            fence.bindConnection(
                connectionB,
                generation: generationB
            )
        )

        // Old connection cannot activate.

        #expect(!fence.activate(sessionA))

        #expect(fence.activate(sessionB))

        // Old failure callback cannot close B.

        fence.closeTransport(
            generation: generationA
        )

        fence.closeConnection(
            connectionA,
            generation: generationA
        )

        #expect(fence.isActive(sessionB))

        // Session-only revocation.

        fence.revoke(sessionB)

        let nextSession = SessionContext(
            connectionID: connectionB,
            sessionID: UUID()
        )

        #expect(fence.activate(nextSession))

        // Explicit complete shutdown.

        fence.closeAllTransports()

        #expect(!fence.isActive(nextSession))
        #expect(!fence.activate(nextSession))

        #expect(
            !fence.isCurrentTransport(generationB)
        )
    }
}
