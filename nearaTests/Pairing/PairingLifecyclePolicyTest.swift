//
//  PairingLifecyclePolicyTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@MainActor
@Suite struct PairingLifecyclePolicyTest {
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
                "[PairingLifecycle] PASS:",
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

        // MARK: - Deadline boundaries

        try check(
            "Before deadline permitted",
            PairingLifecyclePolicy.isBeforeDeadline(
                now: before,
                deadline: deadline
            )
        )

        try check(
            "Exact deadline rejected",
            !PairingLifecyclePolicy.isBeforeDeadline(
                now: deadline,
                deadline: deadline
            )
        )

        try check(
            "After deadline rejected",
            !PairingLifecyclePolicy.isBeforeDeadline(
                now: after,
                deadline: deadline
            )
        )

        try check(
            "Missing deadline rejected",
            !PairingLifecyclePolicy.isBeforeDeadline(
                now: before,
                deadline: nil
            )
        )

        // MARK: - Operation ownership

        let operationA = UUID()
        let operationB = UUID()

        let connectionA = UUID()
        let connectionB = UUID()

        try check(
            "Current operation accepted",
            PairingLifecyclePolicy.ownsOperation(
                expectedID: operationA,
                activeID: operationA
            )
        )

        try check(
            "Obsolete operation rejected",
            !PairingLifecyclePolicy.ownsOperation(
                expectedID: operationA,
                activeID: operationB
            )
        )

        try check(
            "Completed operation rejected",
            !PairingLifecyclePolicy.ownsOperation(
                expectedID: operationA,
                activeID: nil
            )
        )

        try check(
            "Current connection accepted",
            PairingLifecyclePolicy.ownsConnection(
                expectedOperationID: operationA,
                activeOperationID: operationA,

                expectedConnectionID: connectionA,
                activeConnectionID: connectionA
            )
        )

        try check(
            "Old connection rejected within operation",
            !PairingLifecyclePolicy.ownsConnection(
                expectedOperationID: operationA,
                activeOperationID: operationA,

                expectedConnectionID: connectionA,
                activeConnectionID: connectionB
            )
        )

        try check(
            "Old operation rejects connection callback",
            !PairingLifecyclePolicy.ownsConnection(
                expectedOperationID: operationA,
                activeOperationID: operationB,

                expectedConnectionID: connectionA,
                activeConnectionID: connectionA
            )
        )

        try check(
            "Cleared connection rejected",
            !PairingLifecyclePolicy.ownsConnection(
                expectedOperationID: operationA,
                activeOperationID: operationA,

                expectedConnectionID: connectionA,
                activeConnectionID: nil
            )
        )

        // MARK: - Timeout ownership

        func shouldExpire(
            now: ContinuousClock.Instant,

            activeDeadline:
                ContinuousClock.Instant? = deadline,

            activeOperationID:
                UUID? = operationA,

            phaseMatches: Bool = true
        ) -> Bool {
            PairingLifecyclePolicy.shouldExpire(
                now: now,

                scheduledDeadline: deadline,
                activeDeadline: activeDeadline,

                expectedOperationID: operationA,
                activeOperationID: activeOperationID,

                phaseMatches: phaseMatches
            )
        }

        try check(
            "Premature timeout ignored",
            !shouldExpire(now: before)
        )

        try check(
            "Exact deadline expires operation",
            shouldExpire(now: deadline)
        )

        try check(
            "Late timeout expires operation",
            shouldExpire(now: after)
        )

        try check(
            "Cancelled deadline ignores timeout",
            !shouldExpire(
                now: after,
                activeDeadline: nil
            )
        )

        try check(
            "Replaced deadline ignores timeout",
            !shouldExpire(
                now: after,
                activeDeadline:
                    deadline.advanced(
                        by: .seconds(5)
                    )
            )
        )

        try check(
            "Wrong phase ignores timeout",
            !shouldExpire(
                now: after,
                phaseMatches: false
            )
        )

        try check(
            "Replacement operation ignores timeout",
            !shouldExpire(
                now: after,
                activeOperationID: operationB
            )
        )

        try check(
            "Completed operation ignores timeout",
            !shouldExpire(
                now: after,
                activeOperationID: nil
            )
        )

        // MARK: - Failed-attempt policy

        for count in 0..<5 {
            try check(
                "Attempt count \(count) below limit",
                !PairingLifecyclePolicy
                    .attemptLimitReached(
                        failedAttempts: count,
                        maximum: 5
                    )
            )
        }

        try check(
            "Fifth failure reaches limit",
            PairingLifecyclePolicy.attemptLimitReached(
                failedAttempts: 5,
                maximum: 5
            )
        )

        try check(
            "Beyond limit remains rejected",
            PairingLifecyclePolicy.attemptLimitReached(
                failedAttempts: 6,
                maximum: 5
            )
        )

        try check(
            "Invalid maximum fails closed",
            PairingLifecyclePolicy.attemptLimitReached(
                failedAttempts: 0,
                maximum: 0
            )
        )

        // MARK: - Bootstrap coordination

        func shouldAbort(
            bootstrapID: UUID?,
            provisionalID: UUID?,
            submitted: Bool
        ) -> Bool {
            PairingLifecyclePolicy
                .shouldAbortProvisional(
                    bootstrapRequestID: bootstrapID,
                    provisionalRequestID: provisionalID,
                    responseWasSubmitted: submitted
                )
        }

        try check(
            "Matching bootstrap failure aborts provisional",
            shouldAbort(
                bootstrapID: operationA,
                provisionalID: operationA,
                submitted: false
            )
        )

        try check(
            "Successful submission preserves provisional",
            !shouldAbort(
                bootstrapID: operationA,
                provisionalID: operationA,
                submitted: true
            )
        )

        try check(
            "Unrelated bootstrap failure ignored",
            !shouldAbort(
                bootstrapID: operationA,
                provisionalID: operationB,
                submitted: false
            )
        )

        try check(
            "Missing provisional request ignored",
            !shouldAbort(
                bootstrapID: operationA,
                provisionalID: nil,
                submitted: false
            )
        )

        try check(
            "Missing bootstrap request ignored",
            !shouldAbort(
                bootstrapID: nil,
                provisionalID: operationA,
                submitted: false
            )
        )

        try check(
            "Two missing IDs do not match",
            !shouldAbort(
                bootstrapID: nil,
                provisionalID: nil,
                submitted: false
            )
        )

        // MARK: - Real invitation manager

        var simulatedNow = start

        let manager = PairingInvitationManager(
            now: {
                simulatedNow
            }
        )

        let hostCard = PairingCard(
            version: 1,
            deviceID: UUID(),
            deviceName: "Test Nearling",
            role: .host,
            certificateFingerprint:
                Data(repeating: 0xA1, count: 32),
            host: "127.0.0.1",
            port: 49321
        )

        let invitationA = try manager.create(
            hostCard: hostCard
        )

        try check(
            "Created invitation is active",
            manager.isActive(
                invitationID:
                    invitationA.invitationID
            )
        )

        try check(
            "Wrong invitation ID rejected",
            !manager.consume(
                invitationID: UUID(),
                secret: invitationA.secret
            )
        )

        try check(
            "Wrong secret rejected",
            !manager.consume(
                invitationID:
                    invitationA.invitationID,

                secret: Data(repeating: 0, count: 31)
            )
        )

        try check(
            "Invalid request preserves invitation",
            manager.isActive(
                invitationID:
                    invitationA.invitationID
            )
        )

        try check(
            "Valid invitation consumed",
            manager.consume(
                invitationID:
                    invitationA.invitationID,

                secret: invitationA.secret
            )
        )

        try check(
            "Consumed invitation becomes inactive",
            manager.activeInvitation == nil
        )

        try check(
            "Invitation replay rejected",
            !manager.consume(
                invitationID:
                    invitationA.invitationID,

                secret: invitationA.secret
            )
        )

        // MARK: - Scoped invalidation

        let invitationB = try manager.create(
            hostCard: hostCard
        )

        manager.invalidate(
            invitationID:
                invitationA.invitationID
        )

        try check(
            "Old invalidation preserves replacement",
            manager.isActive(
                invitationID:
                    invitationB.invitationID
            )
        )

        manager.invalidate(
            invitationID:
                invitationB.invitationID
        )

        try check(
            "Matching invalidation clears invitation",
            manager.activeInvitation == nil
        )

        // MARK: - Exact invitation expiration

        simulatedNow = start

        let invitationC = try manager.create(
            hostCard: hostCard
        )

        let invitationDeadline =
            start.advanced(
                by: .seconds(120)
            )

        simulatedNow =
            invitationDeadline.advanced(
                by: .nanoseconds(-1)
            )

        try check(
            "Invitation valid just before expiration",
            manager.isActive(
                invitationID:
                    invitationC.invitationID
            )
        )

        simulatedNow = invitationDeadline

        try check(
            "Invitation inactive at exact expiration",
            !manager.isActive(
                invitationID:
                    invitationC.invitationID
            )
        )

        try check(
            "Expired invitation cannot be consumed",
            !manager.consume(
                invitationID:
                    invitationC.invitationID,

                secret: invitationC.secret
            )
        )

        try check(
            "Expired consumption clears invitation",
            manager.activeInvitation == nil
        )

        // MARK: - Invitation replacement

        let invitationD = try manager.create(
            hostCard: hostCard
        )

        let invitationE = try manager.create(
            hostCard: hostCard
        )

        try check(
            "Superseded invitation rejected",
            !manager.consume(
                invitationID:
                    invitationD.invitationID,

                secret: invitationD.secret
            )
        )

        try check(
            "Replacement invitation remains active",
            manager.isActive(
                invitationID:
                    invitationE.invitationID
            )
        )

        try check(
            "Replacement invitation consumable",
            manager.consume(
                invitationID:
                    invitationE.invitationID,

                secret: invitationE.secret
            )
        )

        print(
            "[PairingLifecycle] ALL",
            passed,
            "TESTS PASSED"
        )
    }
}
