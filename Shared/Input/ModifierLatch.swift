//
//  ModifierLatch.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

nonisolated struct ModifierLatch: Equatable, Sendable {
    // MARK: - Private Types

    private nonisolated struct KeySlot: Equatable, Sendable {
        var baseState: State = .off
        var pressedAt: ContinuousClock.Instant?
        var lastReleasedAt: ContinuousClock.Instant?
        var ordinaryInputWhileDown = false

        var currentState: State {
            if pressedAt != nil { return .held }

            return baseState
        }

        mutating func press(at instant: ContinuousClock.Instant) {
            guard pressedAt == nil else { return }

            pressedAt = instant
            ordinaryInputWhileDown = false
        }

        mutating func release(at instant: ContinuousClock.Instant) {
            guard let pressStart = pressedAt else { return }

            pressedAt = nil

            let heldDuration = pressStart.duration(to: instant)
            let hadOrdinaryInput = ordinaryInputWhileDown
            ordinaryInputWhileDown = false

            if baseState == .locked {
                baseState = .off
                lastReleasedAt = nil
                return
            }

            if heldDuration >= ModifierLatch.holdThreshold || hadOrdinaryInput {
                baseState = .off
                lastReleasedAt = nil
                return
            }

            switch baseState {
            case .off:
                baseState = .oneShot
                lastReleasedAt = instant

            case .oneShot:
                if let previousRelease = lastReleasedAt {
                    let gap = previousRelease.duration(to: pressStart)
                    if gap >= .zero && gap <= ModifierLatch.doubleTapWindow {
                        baseState = .locked
                        lastReleasedAt = nil
                        return
                    }
                }

                baseState = .off
                lastReleasedAt = nil

            case .held, .locked:
                baseState = .off
                lastReleasedAt = nil
            }
        }

        mutating func ordinaryInputCommitted() {
            if pressedAt != nil {
                ordinaryInputWhileDown = true
            } else if baseState == .oneShot {
                baseState = .off
                lastReleasedAt = nil
            }
        }
    }

    // MARK: - Private Properties

    private var controlSlot = KeySlot()
    private var optionSlot = KeySlot()
    private var commandSlot = KeySlot()
    private var shiftSlot = KeySlot()
    private var fnSlot = KeySlot()

    // MARK: - Private Methods

    private mutating func withSlot(for key: Key, _ body: (inout KeySlot) -> Void) {
        switch key {
        case .control: body(&controlSlot)
        case .option: body(&optionSlot)
        case .command: body(&commandSlot)
        case .shift: body(&shiftSlot)
        case .fn: body(&fnSlot)
        }
    }

    // MARK: - Types

    nonisolated enum Key: CaseIterable, Hashable, Sendable {
        case control
        case option
        case command
        case shift
        case fn
    }

    nonisolated enum State: Equatable, Sendable {
        case off
        case oneShot
        case held
        case locked
    }

    // MARK: - Properties

    static let holdThreshold: Duration = .milliseconds(300)
    static let doubleTapWindow: Duration = .milliseconds(350)

    var modifierMask: UInt8 {
        var mask: UInt8 = 0

        if state(of: .control) != .off { mask |= 0x01 }
        if state(of: .shift) != .off { mask |= 0x02 }
        if state(of: .option) != .off { mask |= 0x04 }
        if state(of: .command) != .off { mask |= 0x08 }

        return mask
    }

    var fnActive: Bool { state(of: .fn) != .off }

    // MARK: - Initialization

    init() {}

    // MARK: - Methods

    mutating func press(_ key: Key, at instant: ContinuousClock.Instant) {
        withSlot(for: key) { slot in slot.press(at: instant) }
    }

    mutating func release(_ key: Key, at instant: ContinuousClock.Instant) {
        withSlot(for: key) { slot in slot.release(at: instant) }
    }

    mutating func ordinaryInputCommitted() {
        controlSlot.ordinaryInputCommitted()
        optionSlot.ordinaryInputCommitted()
        commandSlot.ordinaryInputCommitted()
        shiftSlot.ordinaryInputCommitted()
        fnSlot.ordinaryInputCommitted()
    }

    mutating func releaseAll() { self = ModifierLatch() }

    func state(of key: Key) -> State {
        switch key {
        case .control: return controlSlot.currentState
        case .option: return optionSlot.currentState
        case .command: return commandSlot.currentState
        case .shift: return shiftSlot.currentState
        case .fn: return fnSlot.currentState
        }
    }
}
