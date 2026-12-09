//
//  SessionWorkScopeTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@MainActor
@Suite struct SessionWorkScopeTest {
    enum TestError: Error {
        case failed(String)
    }

    private final class ProbeResource {
        private(set) var cleanupCount = 0

        func cleanup() {
            cleanupCount += 1
        }
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        var passed = 0

        func check(
            _ description: String,
            _ condition: Bool
        ) throws {
            guard condition else {
                throw TestError.failed(description)
            }

            passed += 1

            print(
                "[WorkScopeTest] PASS:",
                description
            )
        }

        let fence = SessionFence()
        let resources = SessionResources()

        let connectionID = UUID()

        let generation = fence.beginTransport()

        try check(
            "Bind authenticated connection",
            fence.bindConnection(
                connectionID,
                generation: generation
            )
        )

        let contextA = SessionContext(
            connectionID: connectionID,
            sessionID: UUID()
        )

        let scopeA = SessionWorkScope(
            context: contextA,
            fence: fence
        )

        defer {
            fence.revokeAll()
            resources.endAll()
            fence.closeAllTransports()
        }

        // MARK: - Inactive scope

        try check(
            "Unactivated scope is inactive",
            !scopeA.isActive
        )

        do {
            try scopeA.checkActive()

            throw TestError.failed(
                "Inactive scope accepted"
            )

        } catch SessionWorkError.inactiveSession {
            try check(
                "Inactive scope throws",
                true
            )
        }

        let premature = ProbeResource()

        try check(
            "Premature adoption rejected",
            !resources.adopt(
                premature,
                scope: scopeA
            ) {
                $0.cleanup()
            }
        )

        try check(
            "Premature resource cleaned",
            premature.cleanupCount == 1
        )

        // MARK: - Active scope

        try resources.begin(contextA)

        try check(
            "Session A activated",
            fence.activate(contextA)
        )

        try scopeA.checkActive()

        try check(
            "Active scope accepted",
            resources.accepts(scopeA)
        )

        var operationCount = 0

        try check(
            "Authorized operation executes",
            scopeA.performIfActive {
                operationCount += 1
            }
        )

        try check(
            "Operation executed once",
            operationCount == 1
        )

        let ownedA = ProbeResource()

        try check(
            "Session A adopts resource",
            resources.adopt(
                ownedA,
                scope: scopeA
            ) {
                $0.cleanup()
            }
        )

        try check(
            "Adopted resource remains alive",
            ownedA.cleanupCount == 0
        )

        // MARK: - Revocation before cleanup

        fence.revoke(contextA)

        try check(
            "Revoked scope inactive",
            !scopeA.isActive
        )

        try check(
            "Revoked scope rejects operations",
            !scopeA.performIfActive {
                operationCount += 1
            }
        )

        try check(
            "Rejected operation had no side effect",
            operationCount == 1
        )

        let lateA = ProbeResource()

        try check(
            "Late adoption rejected before scope cleanup",
            !resources.adopt(
                lateA,
                scope: scopeA
            ) {
                $0.cleanup()
            }
        )

        try check(
            "Late resource immediately cleaned",
            lateA.cleanupCount == 1
        )

        resources.end(contextA)

        try check(
            "Owned resource cleaned on session end",
            ownedA.cleanupCount == 1
        )

        resources.end(contextA)

        try check(
            "Repeated session end is harmless",
            ownedA.cleanupCount == 1
        )

        // MARK: - Replacement session

        let contextB = SessionContext(
            connectionID: connectionID,
            sessionID: UUID()
        )

        let scopeB = SessionWorkScope(
            context: contextB,
            fence: fence
        )

        try resources.begin(contextB)

        try check(
            "Session B activated",
            fence.activate(contextB)
        )

        let ownedB = ProbeResource()

        try check(
            "Replacement session adopts resource",
            resources.adopt(
                ownedB,
                scope: scopeB
            ) {
                $0.cleanup()
            }
        )

        let obsolete = ProbeResource()

        try check(
            "Old scope cannot adopt into replacement",
            !resources.adopt(
                obsolete,
                scope: scopeA
            ) {
                $0.cleanup()
            }
        )

        try check(
            "Obsolete resource cleaned",
            obsolete.cleanupCount == 1
        )

        resources.end(contextA)

        try check(
            "Delayed old cleanup preserves replacement",
            resources.context == contextB
        )

        try check(
            "Replacement resource remains alive",
            ownedB.cleanupCount == 0
        )

        try check(
            "Replacement scope remains active",
            scopeB.isActive
        )

        // MARK: - Transport shutdown

        fence.closeTransport(
            generation: generation
        )

        try check(
            "Transport shutdown revokes scope",
            !scopeB.isActive
        )

        let afterShutdown = ProbeResource()

        try check(
            "Post-shutdown adoption rejected",
            !resources.adopt(
                afterShutdown,
                scope: scopeB
            ) {
                $0.cleanup()
            }
        )

        try check(
            "Post-shutdown resource cleaned",
            afterShutdown.cleanupCount == 1
        )

        resources.end(contextB)

        try check(
            "Replacement resource cleaned",
            ownedB.cleanupCount == 1
        )

        try check(
            "No remaining resource scope",
            resources.context == nil
        )

        print(
            "[WorkScopeTest] ALL",
            passed,
            "CHECKS PASSED"
        )
    }
}
