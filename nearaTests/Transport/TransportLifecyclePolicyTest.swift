//
//  TransportLifecyclePolicyTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct TransportLifecyclePolicyTest {
    enum TestError: Error {
        case failed(String)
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
                "[LifecyclePolicy] PASS:",
                description
            )
        }

        let start = ContinuousClock().now

        let deadline = start.advanced(
            by: .seconds(10)
        )

        let before = deadline.advanced(
            by: .nanoseconds(-1)
        )

        let after = deadline.advanced(
            by: .nanoseconds(1)
        )

        // MARK: - Authentication boundaries

        try check(
            "Authentication before deadline",

            TransportLifecyclePolicy
                .permitsAuthentication(
                    now: before,
                    deadline: deadline
                )
        )

        try check(
            "Authentication at deadline rejected",

            !TransportLifecyclePolicy
                .permitsAuthentication(
                    now: deadline,
                    deadline: deadline
                )
        )

        try check(
            "Authentication after deadline rejected",

            !TransportLifecyclePolicy
                .permitsAuthentication(
                    now: after,
                    deadline: deadline
                )
        )

        try check(
            "Missing deadline rejected",

            !TransportLifecyclePolicy
                .permitsAuthentication(
                    now: before,
                    deadline: nil
                )
        )

        // MARK: - Transport setup

        let fence = SessionFence()

        let generationA =
            fence.beginTransport()

        let connectionA = UUID()

        func shouldExpire(
            now: ContinuousClock.Instant,
            scheduledDeadline:
                ContinuousClock.Instant = deadline,

            activeDeadline:
                ContinuousClock.Instant? = deadline,

            scheduledConnectionID:
                UUID = connectionA,

            activeConnectionID:
                UUID? = connectionA,

            authenticatedConnectionID:
                UUID? = nil,

            generation:
                UUID = generationA
        ) -> Bool {
            TransportLifecyclePolicy
                .shouldExpireAuthentication(
                    now: now,

                    scheduledDeadline:
                        scheduledDeadline,

                    activeDeadline:
                        activeDeadline,

                    scheduledConnectionID:
                        scheduledConnectionID,

                    activeConnectionID:
                        activeConnectionID,

                    authenticatedConnectionID:
                        authenticatedConnectionID,

                    generation: generation,

                    fence: fence
                )
        }

        // MARK: - Timeout boundaries

        try check(
            "Premature timeout ignored",

            !shouldExpire(now: before)
        )

        try check(
            "Timeout at exact deadline",

            shouldExpire(now: deadline)
        )

        try check(
            "Timeout after deadline",

            shouldExpire(now: after)
        )

        try check(
            "Cleared deadline ignores timeout",

            !shouldExpire(
                now: after,
                activeDeadline: nil
            )
        )

        try check(
            "Replaced deadline ignores old timeout",

            !shouldExpire(
                now: after,
                activeDeadline: deadline.advanced(
                    by: .seconds(5)
                )
            )
        )

        try check(
            "Different connection ignores timeout",

            !shouldExpire(
                now: after,
                activeConnectionID: UUID()
            )
        )

        try check(
            "Missing connection ignores timeout",

            !shouldExpire(
                now: after,
                activeConnectionID: nil
            )
        )

        // MARK: - Authentication succeeds

        try check(
            "Bind authenticated connection",

            fence.bindConnection(
                connectionA,
                generation: generationA
            )
        )

        try check(
            "Authenticated connection ignores timeout",

            !shouldExpire(
                now: after,

                authenticatedConnectionID:
                    connectionA
            )
        )

        // MARK: - Event delivery

        try check(
            "Current nonterminal event permitted",

            TransportLifecyclePolicy
                .permitsEventDelivery(
                    isTerminal: false,
                    generation: generationA,
                    fence: fence
                )
        )

        // MARK: - Current failure ownership

        try check(
            "Current connection owns send failure",

            TransportLifecyclePolicy
                .ownsConnectionFailure(
                    generation: generationA,
                    activeGeneration: generationA,

                    failedConnectionID:
                        connectionA,

                    activeConnectionID:
                        connectionA,

                    fence: fence
                )
        )

        try check(
            "Wrong connection rejects send failure",

            !TransportLifecyclePolicy
                .ownsConnectionFailure(
                    generation: generationA,
                    activeGeneration: generationA,

                    failedConnectionID:
                        UUID(),

                    activeConnectionID:
                        connectionA,

                    fence: fence
                )
        )

        // MARK: - First terminal operation

        try check(
            "Current termination permitted",

            TransportLifecyclePolicy
                .permitsTermination(
                    generation: generationA,

                    activeGeneration:
                        generationA,

                    fence: fence
                )
        )

        fence.closeTransport(
            generation: generationA
        )

        try check(
            "Closed generation rejects nonterminal event",

            !TransportLifecyclePolicy
                .permitsEventDelivery(
                    isTerminal: false,
                    generation: generationA,
                    fence: fence
                )
        )

        try check(
            "Closed generation permits terminal event",

            TransportLifecyclePolicy
                .permitsEventDelivery(
                    isTerminal: true,
                    generation: generationA,
                    fence: fence
                )
        )

        try check(
            "Duplicate termination rejected",

            !TransportLifecyclePolicy
                .permitsTermination(
                    generation: generationA,

                    activeGeneration:
                        generationA,

                    fence: fence
                )
        )

        try check(
            "Closed generation ignores timeout",

            !shouldExpire(now: after)
        )

        // MARK: - Replacement transport

        let generationB =
            fence.beginTransport()

        let connectionB = UUID()

        try check(
            "Replacement generation differs",

            generationB != generationA
        )

        try check(
            "Replacement connection binds",

            fence.bindConnection(
                connectionB,
                generation: generationB
            )
        )

        let sessionB = SessionContext(
            connectionID: connectionB,
            sessionID: UUID()
        )

        try check(
            "Replacement session activates",

            fence.activate(sessionB)
        )

        // MARK: - Obsolete work

        try check(
            "Old timeout cannot expire replacement",

            !shouldExpire(
                now: after,

                activeConnectionID:
                    connectionB,

                authenticatedConnectionID:
                    connectionB
            )
        )

        try check(
            "Old timeout rejected by generation alone",

            !shouldExpire(
                now: after,
                generation: generationA
            )
        )

        try check(
            "Old pending message rejected",

            !TransportLifecyclePolicy
                .permitsEventDelivery(
                    isTerminal: false,
                    generation: generationA,
                    fence: fence
                )
        )

        try check(
            "Old terminal event remains deliverable",

            TransportLifecyclePolicy
                .permitsEventDelivery(
                    isTerminal: true,
                    generation: generationA,
                    fence: fence
                )
        )

        try check(
            "Delayed send failure rejected",

            !TransportLifecyclePolicy
                .ownsConnectionFailure(
                    generation: generationA,
                    activeGeneration: generationB,

                    failedConnectionID:
                        connectionA,

                    activeConnectionID:
                        connectionB,

                    fence: fence
                )
        )

        try check(
            "Failure rejected by fence generation alone",

            !TransportLifecyclePolicy
                .ownsConnectionFailure(
                    generation: generationA,
                    activeGeneration: generationA,

                    failedConnectionID:
                        connectionA,

                    activeConnectionID:
                        connectionA,

                    fence: fence
                )
        )

        try check(
            "Old termination cannot close replacement",

            !TransportLifecyclePolicy
                .permitsTermination(
                    generation: generationA,

                    activeGeneration:
                        generationB,

                    fence: fence
                )
        )

        fence.closeTransport(
            generation: generationA
        )

        try check(
            "Replacement session remains active",

            fence.isActive(sessionB)
        )

        // MARK: - Explicit repeated shutdown

        fence.closeAllTransports()
        fence.closeAllTransports()

        try check(
            "Repeated shutdown revokes session",

            !fence.isActive(sessionB)
        )

        try check(
            "Repeated shutdown revokes generation",

            !fence.isCurrentTransport(generationB)
        )

        try check(
            "Shutdown rejects control submission",

            !fence.performIfAuthenticated(
                connectionID: connectionB
            ) {
                Issue.record(
                    "Unauthorized control submission"
                )
            }
        )

        try check(
            "Shutdown rejects session submission",

            !fence.performIfActive(sessionB) {
                Issue.record(
                    "Unauthorized session submission"
                )
            }
        )

        try check(
            "Shutdown rejects pending messages",

            !TransportLifecyclePolicy
                .permitsEventDelivery(
                    isTerminal: false,
                    generation: generationB,
                    fence: fence
                )
        )

        print(
            "[LifecyclePolicy] ALL",
            passed,
            "TESTS PASSED"
        )
    }
}
