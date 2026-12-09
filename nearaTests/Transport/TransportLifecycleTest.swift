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

        // Test 1: No authenticated transport.

        #expect(!fence.activate(sessionA))

        print("[TransportTest] Unbound activation rejected: PASS")

        // Test 2: Transport started, but not authenticated.

        let generationA = fence.beginTransport()

        #expect(!fence.activate(sessionA))

        print("[TransportTest] Pre-auth activation rejected: PASS")

        // Test 3: Bind authenticated connection.

        #expect(
            fence.bindConnection(
                connectionA,
                generation: generationA
            )
        )

        #expect(fence.activate(sessionA))

        print("[TransportTest] Authenticated activation: PASS")

        // Test 4: Disconnect immediately revokes access.

        fence.closeTransport(
            generation: generationA
        )

        #expect(!fence.isActive(sessionA))
        #expect(!fence.activate(sessionA))

        print("[TransportTest] Activation after disconnect rejected: PASS")

        // Test 5: Stale authentication callback.

        #expect(
            !fence.bindConnection(
                connectionA,
                generation: generationA
            )
        )

        print("[TransportTest] Stale authentication rejected: PASS")

        // Test 6: Start an independent transport.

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

        // Test 7: Old connection cannot activate.

        #expect(!fence.activate(sessionA))

        #expect(fence.activate(sessionB))

        print("[TransportTest] Old connection activation rejected: PASS")

        // Test 8: Old failure callback cannot close B.

        fence.closeTransport(
            generation: generationA
        )

        fence.closeConnection(
            connectionA,
            generation: generationA
        )

        #expect(fence.isActive(sessionB))

        print("[TransportTest] Stale transport cleanup isolated: PASS")

        // Test 9: Session-only revocation.

        fence.revoke(sessionB)

        let nextSession = SessionContext(
            connectionID: connectionB,
            sessionID: UUID()
        )

        #expect(fence.activate(nextSession))

        print("[TransportTest] Connection preserved across sessions: PASS")

        // Test 10: Explicit complete shutdown.

        fence.closeAllTransports()

        #expect(!fence.isActive(nextSession))
        #expect(!fence.activate(nextSession))

        #expect(
            !fence.isCurrentTransport(generationB)
        )

        print("[TransportTest] Complete transport shutdown: PASS")
    }
}
