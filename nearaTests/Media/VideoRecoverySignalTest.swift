//
//  VideoRecoverySignalTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct VideoRecoverySignalTest {
    enum TestError: Error {
        case failed(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        func check(
            _ condition: Bool,
            _ description: String
        ) throws {
            guard condition else {
                throw TestError.failed(description)
            }

            print(
                "[VideoRecovery] PASS:",
                description
            )
        }

        let signal = VideoRecoverySignal()

        try check(
            !signal.consume(),
            "Initially no recovery pending"
        )

        try check(
            signal.signal(),
            "First failure admitted"
        )

        try check(
            !signal.signal(),
            "Repeated failure coalesced"
        )

        try check(
            signal.consume(),
            "Pending recovery consumed"
        )

        try check(
            !signal.consume(),
            "Consumption is one-shot"
        )

        try check(
            signal.signal(),
            "New recovery admitted"
        )

        signal.close()

        try check(
            !signal.consume(),
            "Close discards pending signal"
        )

        try check(
            !signal.signal(),
            "Closed signal rejects new failures"
        )

        let concurrentSignal =
            VideoRecoverySignal()

        let accepted =
            VideoSubmissionBudget(limit: 100)

        // Retain successful tickets to count
        // successful signal admissions.
        let collector = TicketCollector()

        DispatchQueue.concurrentPerform(
            iterations: 100
        ) { _ in
            if concurrentSignal.signal(),
                let ticket = accepted.acquire()
            {
                collector.append(ticket)
            }
        }

        try check(
            accepted.outstandingCount == 1,
            "100 concurrent failures coalesce"
        )

        try check(
            concurrentSignal.consume(),
            "Concurrent recovery consumed"
        )

        collector.clear()

        try check(
            accepted.outstandingCount == 0,
            "Temporary accounting drained"
        )

        concurrentSignal.close()

        try check(
            !concurrentSignal.signal(),
            "Concurrent signal closes terminally"
        )

        print("[VideoRecovery] ALL CHECKS PASSED")
    }

    private final class TicketCollector:
        @unchecked Sendable
    {
        private let lock = NSLock()

        private var tickets: [VideoSubmissionBudget.Ticket] = []

        func append(
            _ ticket: VideoSubmissionBudget.Ticket
        ) {
            lock.lock()
            defer { lock.unlock() }

            tickets.append(ticket)
        }

        func clear() {
            lock.lock()
            defer { lock.unlock() }

            tickets.removeAll()
        }
    }
}
