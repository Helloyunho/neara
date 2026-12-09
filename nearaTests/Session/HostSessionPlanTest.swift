//
//  HostSessionPlanTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct HostSessionPlanTest {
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

            print("[HostSessionPlan] PASS:", description)
        }

        // MARK: - Plan derivation

        let allPlan = HostSessionResourcePlan.plan(for: .all)
        try check(
            allPlan.display && allPlan.keyboard && allPlan.audio && allPlan.touch,
            "plan(for: .all) enables display, keyboard, audio, and touch"
        )

        let videoOnlyPlan = HostSessionResourcePlan.plan(
            for: [.videoStreaming]
        )
        try check(
            videoOnlyPlan.display && !videoOnlyPlan.keyboard && !videoOnlyPlan.audio
                && !videoOnlyPlan.touch,
            "plan(for: [.videoStreaming]) enables display only"
        )

        // MARK: - Transition all -> [.videoStreaming]

        let downgradeActions = allPlan.transition(
            to: videoOnlyPlan
        )
        try check(
            downgradeActions == [
                .releaseAndDestroyKeyboard,
                .stopAudio,
                .disableTouch,
            ],
            "transition(all -> [.videoStreaming]) releases keyboard, stops audio, disables touch"
        )

        // MARK: - revokingKeyboardReleasesKeys

        let videoAndKeyboardPlan = HostSessionResourcePlan.plan(
            for: [.videoStreaming, .keyboardInput]
        )
        let revokeKeyboardActions = videoAndKeyboardPlan.transition(
            to: videoOnlyPlan
        )
        try check(
            revokeKeyboardActions == [.releaseAndDestroyKeyboard]
                && downgradeActions.contains(.releaseAndDestroyKeyboard),
            "revokingKeyboardReleasesKeys emits releaseAndDestroyKeyboard"
        )

        // MARK: - Transition [.videoStreaming] -> all

        let upgradeActions = videoOnlyPlan.transition(
            to: allPlan
        )
        try check(
            upgradeActions == [
                .createKeyboard,
                .startAudio,
                .enableTouch,
            ],
            "transition([.videoStreaming] -> all) creates keyboard, starts audio, enables touch"
        )

        // MARK: - Idempotence

        try check(
            allPlan.transition(to: allPlan).isEmpty
                && videoOnlyPlan.transition(to: videoOnlyPlan).isEmpty
                && HostSessionResourcePlan.empty.transition(to: .empty).isEmpty,
            "transition(same -> same) is empty"
        )

        // MARK: - Full session start/end ordering

        let startActions = HostSessionResourcePlan.empty.transition(
            to: allPlan
        )
        try check(
            startActions == [
                .createDisplay,
                .createKeyboard,
                .startAudio,
                .enableTouch,
            ],
            "Starting session creates display before keyboard, audio, and touch"
        )

        let endActions = allPlan.transition(
            to: .empty
        )
        try check(
            endActions == [
                .releaseAndDestroyKeyboard,
                .stopAudio,
                .disableTouch,
                .destroyDisplay,
            ],
            "Ending session releases keyboard/audio/touch before destroying display"
        )

        print("[HostSessionPlan] ALL CHECKS PASSED")
    }
}
