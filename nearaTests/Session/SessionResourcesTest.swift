//
//  SessionResourcesTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@MainActor
@Suite struct SessionResourcesTest {
    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        let resources = SessionResources()

        let connectionID = UUID()

        let sessionA = SessionContext(
            connectionID: connectionID,
            sessionID: UUID()
        )

        let sessionB = SessionContext(
            connectionID: connectionID,
            sessionID: UUID()
        )

        try resources.begin(sessionA)

        #expect(
            resources.context == sessionA
        )

        print("[ResourcesTest] Scope creation: PASS")

        var cleanupOrder: [String] = []

        resources.registerCleanup(context: sessionA) {
            cleanupOrder.append("capture")
        }

        resources.registerCleanup(context: sessionA) {
            cleanupOrder.append("encoder")
        }

        resources.registerCleanup(context: sessionA) {
            cleanupOrder.append("sender")
        }

        let task = Task<Void, Never> {
            do {
                try await Task.sleep(
                    for: .seconds(60)
                )
            } catch {
                // Cancellation is expected.
            }
        }

        resources.register(
            task,
            context: sessionA
        )

        #expect(!task.isCancelled)

        resources.end(sessionA)

        #expect(resources.context == nil)

        #expect(task.isCancelled)

        print("[ResourcesTest] Task cancellation requested: PASS")

        #expect(
            cleanupOrder == [
                "sender",
                "encoder",
                "capture",
            ]
        )

        print("[ResourcesTest] Reverse cleanup order: PASS")

        resources.end(sessionA)
        resources.endAll()
        resources.endAll()

        #expect(cleanupOrder.count == 3)

        print("[ResourcesTest] Idempotent cleanup: PASS")

        var staleCleanupCount = 0

        resources.registerCleanup(context: sessionA) {
            staleCleanupCount += 1
        }

        #expect(staleCleanupCount == 1)

        let staleTask = Task<Void, Never> {
            do {
                try await Task.sleep(
                    for: .seconds(60)
                )
            } catch {
                // Cancellation is expected.
            }
        }

        resources.register(
            staleTask,
            context: sessionA
        )

        #expect(staleTask.isCancelled)

        print("[ResourcesTest] Stale resource rejected: PASS")
        try resources.begin(sessionB)

        var sessionBCleanupCount = 0

        resources.registerCleanup(context: sessionB) {
            sessionBCleanupCount += 1
        }

        // Delayed cleanup from Session A.
        resources.end(sessionA)

        #expect(
            resources.context == sessionB
        )

        #expect(sessionBCleanupCount == 0)

        print("[ResourcesTest] Stale cleanup isolation: PASS")

        resources.end(sessionB)

        #expect(resources.context == nil)
        #expect(sessionBCleanupCount == 1)

        print("[ResourcesTest] Replacement scope cleanup: PASS")
    }
}
