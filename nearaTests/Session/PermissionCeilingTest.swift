//
//  PermissionCeilingTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct PermissionCeilingTest {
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

            print("[PermissionCeiling] PASS:", description)
        }

        // MARK: - Subset applies immediately

        let subsetDecision = try PermissionCeiling.decide(
            requested: [.videoStreaming],
            savedGrant: .all
        )
        try check(
            subsetDecision == .apply([.videoStreaming]),
            "Subset of savedGrant returns .apply(requested)"
        )

        // MARK: - Equal applies immediately

        let equalSet: SessionCapabilities = [
            .videoStreaming,
            .touchInput,
        ]
        let equalDecision = try PermissionCeiling.decide(
            requested: equalSet,
            savedGrant: equalSet
        )
        try check(
            equalDecision == .apply(equalSet),
            "Equal to savedGrant returns .apply(requested)"
        )

        // MARK: - Requesting above ceiling needs approval with exact extra

        let videoAndAudio: SessionCapabilities = [
            .videoStreaming,
            .audioStreaming,
        ]
        let escalationDecision = try PermissionCeiling.decide(
            requested: videoAndAudio,
            savedGrant: [.videoStreaming]
        )
        try check(
            escalationDecision
                == .needsApproval(
                    requested: videoAndAudio,
                    extra: [.audioStreaming]
                ),
            "[.videoStreaming, .audioStreaming] over [.videoStreaming] needs approval for [.audioStreaming]"
        )

        // MARK: - Lowering does not change saved grant

        let saved: SessionCapabilities = [
            .videoStreaming,
            .touchInput,
            .audioStreaming,
        ]
        let lowerDecision = try PermissionCeiling.decide(
            requested: [.videoStreaming],
            savedGrant: saved
        )
        try check(
            lowerDecision == .apply([.videoStreaming]),
            "Lowering within saved grant applies without approval"
        )
        let restoredDecision = try PermissionCeiling.decide(
            requested: saved,
            savedGrant: saved
        )
        try check(
            restoredDecision == .apply(saved),
            "Restoring up to unchanged saved grant applies without approval"
        )

        // MARK: - approve unions savedGrant and requested

        let raised = PermissionCeiling.approve(
            requested: [.videoStreaming, .audioStreaming],
            savedGrant: [.videoStreaming, .touchInput]
        )
        try check(
            raised == [
                .videoStreaming,
                .touchInput,
                .audioStreaming,
            ],
            "approve unions requested into savedGrant"
        )

        // MARK: - Invalid capability sets throw

        do {
            _ = try PermissionCeiling.decide(
                requested: [.touchInput],
                savedGrant: .all
            )
            throw TestError.failed(
                "[.touchInput] alone should throw"
            )
        } catch SessionAuthorizationError.invalidCapabilityCombination {
            try check(
                true,
                "[.touchInput] alone throws invalidCapabilityCombination"
            )
        }

        do {
            _ = try PermissionCeiling.decide(
                requested: [],
                savedGrant: .all
            )
            throw TestError.failed(
                "Empty requested capabilities should throw"
            )
        } catch SessionAuthorizationError.emptyCapabilities {
            try check(
                true,
                "Empty capabilities throws emptyCapabilities"
            )
        }

        do {
            _ = try PermissionCeiling.decide(
                requested: SessionCapabilities(rawValue: 0x81),
                savedGrant: .all
            )
            throw TestError.failed(
                "Unknown capability bits should throw"
            )
        } catch SessionAuthorizationError.unknownCapabilities {
            try check(
                true,
                "Unknown capability bits throws unknownCapabilities"
            )
        }

        print("[PermissionCeiling] ALL CHECKS PASSED")
    }
}
