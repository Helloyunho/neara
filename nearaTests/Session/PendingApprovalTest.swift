//
//  PendingApprovalTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct PendingApprovalTest {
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

            print("[PendingApproval] PASS:", description)
        }

        let deadline = ContinuousClock().now.advanced(by: .seconds(60))
        let requestID = UUID()
        let connectionA = UUID()
        let extra: SessionCapabilities = [.touchInput, .keyboardInput]
        let approval = PendingApproval(
            id: requestID,
            connectionID: connectionA,
            deviceName: "My iPad",
            kind: .session,
            extra: extra,
            deadline: deadline
        )

        // MARK: - secondAnswerIgnored

        var ledger = ApprovalLedger()
        ledger.add(approval)
        try check(
            ledger.pending.count == 1,
            "add appends pending approval"
        )

        let first = ledger.resolve(id: requestID, .allow(extra))
        try check(
            first == approval && ledger.pending.isEmpty,
            "first resolve returns the approval and removes it"
        )

        let second = ledger.resolve(id: requestID, .deny)
        try check(
            second == nil,
            "secondAnswerIgnored: second resolve returns nil"
        )

        let third = ledger.resolve(id: requestID, .timedOut)
        try check(
            third == nil,
            "third resolve (timedOut) also returns nil"
        )

        // MARK: - Unknown ID

        let unknown = ledger.resolve(id: UUID(), .deny)
        try check(
            unknown == nil,
            "unknown id returns nil"
        )

        // MARK: - PermissionPromptContent strings

        try check(
            PermissionPromptContent.title(for: approval) == "My iPad wants to use this Mac",
            "session title matches exact string"
        )

        try check(
            PermissionPromptContent.body(for: approval) == "Touch, Keyboard",
            "body lists Touch, Keyboard"
        )

        let changeApproval = PendingApproval(
            id: UUID(),
            connectionID: connectionA,
            deviceName: "My iPad",
            kind: .permissionChange,
            extra: [.videoStreaming, .audioStreaming],
            deadline: deadline
        )
        try check(
            PermissionPromptContent.title(for: changeApproval) == "My iPad wants more access"
                && PermissionPromptContent.body(for: changeApproval) == "Audio",
            "permissionChange title matches and video is never listed in body"
        )

        // MARK: - Action ID mapping

        try check(
            PermissionPromptContent.categoryID == "neara.approval"
                && PermissionPromptContent.allowActionID == "neara.allow"
                && PermissionPromptContent.denyActionID == "neara.deny",
            "category and action identifiers match spec"
        )

        try check(
            PermissionPromptContent.answer(
                forActionID: "neara.allow",
                approval: approval
            ) == .allow(extra),
            "answer(forActionID: neara.allow) returns .allow(extra)"
        )

        try check(
            PermissionPromptContent.answer(
                forActionID: "neara.deny",
                approval: approval
            ) == .deny,
            "answer(forActionID: neara.deny) returns .deny"
        )

        try check(
            PermissionPromptContent.answer(
                forActionID: "neara.other",
                approval: approval
            ) == nil,
            "answer(forActionID: other) returns nil"
        )

        // MARK: - Notification userInfo carries approval ID and connectionID

        let userInfo = PermissionPromptContent.userInfo(for: approval)
        try check(
            PermissionPromptContent.approvalID(from: userInfo) == approval.id
                && PermissionPromptContent.connectionID(from: userInfo) == connectionA,
            "notification userInfo carries approval id and connectionID"
        )

        // MARK: - twoPendingResolveIndependently

        let connectionB = UUID()
        let approvalA = PendingApproval(
            id: UUID(),
            connectionID: connectionA,
            deviceName: "iPad Air",
            kind: .session,
            extra: [.touchInput],
            deadline: deadline
        )
        let approvalB = PendingApproval(
            id: UUID(),
            connectionID: connectionB,
            deviceName: "iPad Pro",
            kind: .permissionChange,
            extra: [.keyboardInput],
            deadline: deadline
        )

        var multiLedger = ApprovalLedger()
        multiLedger.add(approvalA)
        multiLedger.add(approvalB)

        try check(
            multiLedger.pending == [approvalA, approvalB],
            "twoPendingResolveIndependently: oldest-first ordering preserved"
        )

        let wrongConnection = multiLedger.resolve(
            id: approvalA.id,
            connectionID: connectionB,
            .allow([.touchInput])
        )
        try check(
            wrongConnection == nil && multiLedger.pending == [approvalA, approvalB],
            "twoPendingResolveIndependently: mismatched connectionID is ignored"
        )

        let resolvedA = multiLedger.resolve(
            id: approvalA.id,
            connectionID: connectionA,
            .allow([.touchInput])
        )
        try check(
            resolvedA == approvalA && multiLedger.pending == [approvalB],
            "twoPendingResolveIndependently: answering A leaves B pending"
        )

        let duplicateA = multiLedger.resolve(
            id: approvalA.id,
            connectionID: connectionA,
            .deny
        )
        try check(
            duplicateA == nil && multiLedger.pending == [approvalB],
            "twoPendingResolveIndependently: duplicate answer on A is ignored"
        )

        let resolvedB = multiLedger.resolve(
            id: approvalB.id,
            connectionID: connectionB,
            .deny
        )
        try check(
            resolvedB == approvalB && multiLedger.pending.isEmpty,
            "twoPendingResolveIndependently: answering B empties ledger"
        )

        let duplicateB = multiLedger.resolve(
            id: approvalB.id,
            connectionID: connectionB,
            .timedOut
        )
        try check(
            duplicateB == nil,
            "twoPendingResolveIndependently: duplicate answer on B is ignored"
        )

        // Per-connection removal only clears that connection's approvals.
        multiLedger.add(approvalA)
        multiLedger.add(approvalB)
        let removedForA = multiLedger.removeAll(for: connectionA)
        try check(
            removedForA == [approvalA] && multiLedger.pending == [approvalB],
            "removeAll(for: connectionA) leaves connectionB pending"
        )

        print("[PendingApproval] ALL CHECKS PASSED")
    }
}
