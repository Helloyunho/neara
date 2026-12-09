//
//  SessionFenceConcurrencyTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct SessionFenceConcurrencyTest {
    private static func wait(
        _ semaphore: DispatchSemaphore
    ) {
        #expect(
            semaphore.wait(
                timeout: .now() + 5
            ) == .success,
            "Synchronization timed out"
        )
    }

    @Test func run() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                Self.runSuite()
                continuation.resume()
            }
        }
    }

    private static func runSuite() {
        testQueuedWorkAfterRevocation()
        testSubmissionBeforeRevocation()
        testConcurrentRevocation()

        print("[Concurrency] All fence tests passed")
    }

    private static func testQueuedWorkAfterRevocation() {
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

        #expect(fence.activate(sessionA))

        let queue = DispatchQueue(
            label: "neara.test.queued-revocation"
        )

        let workQueued = DispatchSemaphore(value: 0)
        let allowExecution = DispatchSemaphore(value: 0)
        let workFinished = DispatchSemaphore(value: 0)

        queue.async {
            workQueued.signal()

            wait(allowExecution)

            let submitted = fence.performIfActive(
                sessionA
            ) {
                Issue.record(
                    "Revoked work reached submission"
                )
            }

            #expect(!submitted)

            workFinished.signal()
        }

        wait(workQueued)

        // The old operation is waiting to execute.
        fence.revoke(sessionA)

        // Establish a new session on the same connection.
        #expect(fence.activate(sessionB))

        // Allow the old queued operation to continue.
        allowExecution.signal()

        wait(workFinished)

        #expect(fence.isActive(sessionB))

        print("[Concurrency] Queued revoked work rejected: PASS")
        print("[Concurrency] Replacement session preserved: PASS")
    }

    private static func testSubmissionBeforeRevocation() {
        let fence = SessionFence()

        let context = SessionContext(
            connectionID: UUID(),
            sessionID: UUID()
        )

        let generation = fence.beginTransport()

        #expect(
            fence.bindConnection(
                context.connectionID,
                generation: generation
            )
        )

        #expect(fence.activate(context))

        let submissionEntered =
            DispatchSemaphore(value: 0)

        let allowSubmissionToFinish =
            DispatchSemaphore(value: 0)

        let revocationStarted =
            DispatchSemaphore(value: 0)

        let submissionFinished =
            DispatchSemaphore(value: 0)

        let revocationFinished =
            DispatchSemaphore(value: 0)

        let submissionQueue = DispatchQueue(
            label: "neara.test.submission"
        )

        let revocationQueue = DispatchQueue(
            label: "neara.test.revocation"
        )

        submissionQueue.async {
            let submitted = fence.performIfActive(
                context
            ) {
                submissionEntered.signal()

                // TEST ONLY:
                // Intentionally hold the fence lock.
                wait(allowSubmissionToFinish)
            }

            #expect(submitted)

            submissionFinished.signal()
        }

        wait(submissionEntered)

        revocationQueue.async {
            revocationStarted.signal()

            fence.revoke(context)

            revocationFinished.signal()
        }

        wait(revocationStarted)

        // Let the already-admitted submission finish.
        allowSubmissionToFinish.signal()

        wait(submissionFinished)
        wait(revocationFinished)

        #expect(!fence.isActive(context))

        let lateSubmission = fence.performIfActive(
            context
        ) {
            Issue.record(
                "Late submission was accepted"
            )
        }

        #expect(!lateSubmission)

        print("[Concurrency] Admitted submission completed: PASS")
        print("[Concurrency] Post-revocation submission rejected: PASS")
    }

    private static func testConcurrentRevocation() {
        for _ in 0..<1000 {
            let fence = SessionFence()

            let context = SessionContext(
                connectionID: UUID(),
                sessionID: UUID()
            )

            let generation = fence.beginTransport()

            #expect(
                fence.bindConnection(
                    context.connectionID,
                    generation: generation
                )
            )

            #expect(fence.activate(context))

            let group = DispatchGroup()

            let queue = DispatchQueue.global(
                qos: .userInitiated
            )

            queue.async(group: group) {
                _ = fence.performIfActive(context) {
                    // Simulated synchronous submission.
                }
            }

            queue.async(group: group) {
                fence.revoke(context)
            }

            #expect(
                group.wait(
                    timeout: .now() + 5
                ) == .success,
                "Concurrent test timed out"
            )

            #expect(!fence.isActive(context))

            let accepted = fence.performIfActive(
                context
            ) {
                Issue.record(
                    "Revoked session accepted work"
                )
            }

            #expect(!accepted)
        }

        print("[Concurrency] 1000 submission/revocation races: PASS")
    }
}
