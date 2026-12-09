//
//  ModifierLatchTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct ModifierLatchTest {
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

            print("[ModifierLatch] PASS:", description)
        }

        let t0 = ContinuousClock.now

        // MARK: - tapGivesOneShot

        do {
            var latch = ModifierLatch()
            latch.press(.command, at: t0)
            let whileDown = latch.state(of: .command)
            let downMask = latch.modifierMask

            latch.release(.command, at: t0.advanced(by: .milliseconds(80)))

            try check(
                whileDown == .held && downMask == 0x08 && latch.state(of: .command) == .oneShot
                    && latch.modifierMask == 0x08,
                "tapGivesOneShot"
            )
        }

        // MARK: - keyReleaseConsumesOneShot

        do {
            var latch = ModifierLatch()
            latch.press(.command, at: t0)
            latch.release(.command, at: t0.advanced(by: .milliseconds(80)))
            latch.ordinaryInputCommitted()

            try check(
                latch.state(of: .command) == .off && latch.modifierMask == 0,
                "keyReleaseConsumesOneShot"
            )
        }

        // MARK: - touchEndConsumesOneShot

        do {
            var latch = ModifierLatch()
            latch.press(.command, at: t0)
            latch.release(.command, at: t0.advanced(by: .milliseconds(60)))
            latch.ordinaryInputCommitted()

            try check(
                latch.state(of: .command) == .off && latch.modifierMask == 0,
                "touchEndConsumesOneShot"
            )
        }

        // MARK: - holdKeepsUntilLift

        do {
            var latch = ModifierLatch()
            latch.press(.shift, at: t0)
            let heldState = latch.state(of: .shift)
            let heldMask = latch.modifierMask

            latch.release(.shift, at: t0.advanced(by: .milliseconds(400)))

            try check(
                heldState == .held && heldMask == 0x02 && latch.state(of: .shift) == .off
                    && latch.modifierMask == 0,
                "holdKeepsUntilLift"
            )
        }

        // MARK: - holdWithKeyThenQuickLiftIsOff

        do {
            var latch = ModifierLatch()
            latch.press(.command, at: t0)
            latch.ordinaryInputCommitted()
            let stateStillDown = latch.state(of: .command)
            let maskStillDown = latch.modifierMask

            latch.release(.command, at: t0.advanced(by: .milliseconds(100)))

            try check(
                stateStillDown == .held && maskStillDown == 0x08
                    && latch.state(of: .command) == .off
                    && latch.modifierMask == 0,
                "holdWithKeyThenQuickLiftIsOff"
            )
        }

        // MARK: - doubleTapLocks

        do {
            var latch = ModifierLatch()
            let firstRelease = t0.advanced(by: .milliseconds(50))
            let secondPress = firstRelease.advanced(by: .milliseconds(200))
            let secondRelease = secondPress.advanced(by: .milliseconds(50))

            latch.press(.command, at: t0)
            latch.release(.command, at: firstRelease)
            latch.press(.command, at: secondPress)
            latch.release(.command, at: secondRelease)

            try check(
                latch.state(of: .command) == .locked && latch.modifierMask == 0x08,
                "doubleTapLocks"
            )
        }

        // MARK: - slowSecondTapTurnsOff

        do {
            var latch = ModifierLatch()
            let firstRelease = t0.advanced(by: .milliseconds(50))
            let secondPress = firstRelease.advanced(by: .milliseconds(500))
            let secondRelease = secondPress.advanced(by: .milliseconds(50))

            latch.press(.command, at: t0)
            latch.release(.command, at: firstRelease)
            latch.press(.command, at: secondPress)
            latch.release(.command, at: secondRelease)

            try check(
                latch.state(of: .command) == .off && latch.modifierMask == 0,
                "slowSecondTapTurnsOff"
            )
        }

        // MARK: - tapOnLockedUnlocks

        do {
            var latch = ModifierLatch()
            let r1 = t0.advanced(by: .milliseconds(50))
            let p2 = r1.advanced(by: .milliseconds(150))
            let r2 = p2.advanced(by: .milliseconds(50))
            let p3 = r2.advanced(by: .milliseconds(400))
            let r3 = p3.advanced(by: .milliseconds(50))

            latch.press(.option, at: t0)
            latch.release(.option, at: r1)
            latch.press(.option, at: p2)
            latch.release(.option, at: r2)

            let wasLocked = latch.state(of: .option) == .locked

            latch.press(.option, at: p3)
            latch.release(.option, at: r3)

            try check(
                wasLocked && latch.state(of: .option) == .off && latch.modifierMask == 0,
                "tapOnLockedUnlocks"
            )
        }

        // MARK: - lockedSurvivesKeys

        do {
            var latch = ModifierLatch()
            let r1 = t0.advanced(by: .milliseconds(50))
            let p2 = r1.advanced(by: .milliseconds(100))
            let r2 = p2.advanced(by: .milliseconds(50))

            latch.press(.shift, at: t0)
            latch.release(.shift, at: r1)
            latch.press(.shift, at: p2)
            latch.release(.shift, at: r2)

            latch.ordinaryInputCommitted()
            latch.ordinaryInputCommitted()

            try check(
                latch.state(of: .shift) == .locked && latch.modifierMask == 0x02,
                "lockedSurvivesKeys"
            )
        }

        // MARK: - maskBits

        do {
            var latch = ModifierLatch()
            let releaseAt = t0.advanced(by: .milliseconds(50))

            latch.press(.control, at: t0)
            latch.release(.control, at: releaseAt)
            let controlMask = latch.modifierMask

            latch.press(.shift, at: t0)
            latch.release(.shift, at: releaseAt)
            let controlShiftMask = latch.modifierMask

            latch.press(.option, at: t0)
            latch.release(.option, at: releaseAt)
            let controlShiftOptionMask = latch.modifierMask

            latch.press(.command, at: t0)
            latch.release(.command, at: releaseAt)
            let allFourMask = latch.modifierMask
            let fnBeforeTap = latch.fnActive

            latch.press(.fn, at: t0)
            latch.release(.fn, at: releaseAt)
            let fnAfterTap = latch.fnActive
            let maskWithFn = latch.modifierMask

            var fnOnly = ModifierLatch()
            fnOnly.press(.fn, at: t0)
            fnOnly.release(.fn, at: releaseAt)

            try check(
                controlMask == 0x01 && controlShiftMask == 0x03
                    && controlShiftOptionMask == 0x07
                    && allFourMask == 0x0F && !fnBeforeTap && fnAfterTap && maskWithFn == 0x0F
                    && fnOnly.modifierMask == 0 && fnOnly.fnActive,
                "maskBits"
            )
        }

        // MARK: - releaseAllClears

        do {
            var latch = ModifierLatch()
            let r1 = t0.advanced(by: .milliseconds(50))
            let p2 = r1.advanced(by: .milliseconds(100))
            let r2 = p2.advanced(by: .milliseconds(50))

            // oneShot
            latch.press(.control, at: t0)
            latch.release(.control, at: r1)

            // held
            latch.press(.option, at: t0)

            // locked
            latch.press(.command, at: t0)
            latch.release(.command, at: r1)
            latch.press(.command, at: p2)
            latch.release(.command, at: r2)

            // fn active
            latch.press(.fn, at: t0)
            latch.release(.fn, at: r1)

            latch.releaseAll()

            let allOff = ModifierLatch.Key.allCases.allSatisfy {
                latch.state(of: $0) == .off
            }

            try check(
                allOff && latch.modifierMask == 0 && !latch.fnActive,
                "releaseAllClears"
            )
        }

        print("[ModifierLatch] ALL CHECKS PASSED")
    }
}
