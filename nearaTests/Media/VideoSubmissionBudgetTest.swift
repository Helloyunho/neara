//
//  VideoSubmissionBudgetTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct VideoSubmissionBudgetTest {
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
                "[VideoBudget] PASS:",
                description
            )
        }

        let budget = VideoSubmissionBudget(
            limit: 3
        )

        guard let first = budget.acquire(),
            let second = budget.acquire(),
            let third = budget.acquire()
        else {
            throw TestError.failed(
                "Initial ticket allocation"
            )
        }

        try check(
            budget.outstandingCount == 3,
            "Three submissions admitted"
        )

        try check(
            budget.acquire() == nil,
            "Fourth submission rejected"
        )

        first.finish()

        try check(
            budget.outstandingCount == 2,
            "Completion releases capacity"
        )

        first.finish()

        try check(
            budget.outstandingCount == 2,
            "Duplicate completion harmless"
        )

        guard let replacement = budget.acquire()
        else {
            throw TestError.failed(
                "Replacement ticket allocation"
            )
        }

        try check(
            budget.outstandingCount == 3,
            "Released capacity reusable"
        )

        budget.close()

        try check(
            budget.acquire() == nil,
            "Closed budget rejects submissions"
        )

        second.finish()
        third.finish()
        replacement.finish()

        try check(
            budget.outstandingCount == 0,
            "Outstanding submissions drained"
        )

        try check(
            budget.acquire() == nil,
            "Drained closed budget stays closed"
        )

        budget.close()

        try check(
            budget.outstandingCount == 0,
            "Repeated close harmless"
        )

        let automaticBudget =
            VideoSubmissionBudget(limit: 1)

        var temporaryTicket =
            automaticBudget.acquire()

        try check(
            temporaryTicket != nil && automaticBudget.outstandingCount == 1,
            "Temporary ticket acquired"
        )

        temporaryTicket = nil

        try check(
            automaticBudget.outstandingCount == 0,
            "Ticket destruction releases capacity"
        )

        print(
            "[VideoBudget] ALL CHECKS PASSED"
        )
    }
}
