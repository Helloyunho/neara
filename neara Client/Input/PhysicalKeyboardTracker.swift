//
//  PhysicalKeyboardTracker.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import UIKit

@MainActor final class PhysicalKeyboardTracker {
    // MARK: - Private Properties

    private var pressedUsages: Set<UInt8> = []

    private var snapshot: KeyboardInput {
        var modifiers: UInt8 = 0
        var keys: Set<UInt8> = []

        for usage in pressedUsages {
            if (0xE0...0xE7).contains(usage) {
                modifiers |= UInt8(1) << (usage - 0xE0)
            } else {
                keys.insert(usage)
            }
        }

        return KeyboardInput(modifiers: modifiers, keys: keys)
    }

    // MARK: - Private Methods

    private func usage(for press: UIPress) -> UInt8? {
        guard let key = press.key, let usage = UInt8(exactly: key.keyCode.rawValue) else {
            return nil
        }

        guard KeyboardInput.isSupportedUsage(usage) || (0xE0...0xE7).contains(usage) else {
            return nil
        }

        return usage
    }

    private func publishIfChanged(previous: KeyboardInput) {
        let current = snapshot

        guard current != previous else { return }

        onSnapshotChanged?(current)
    }

    // MARK: - Properties

    var onSnapshotChanged: ((KeyboardInput) -> Void)?

    // MARK: - Methods

    @discardableResult func began(_ presses: Set<UIPress>) -> Set<UIPress> {
        let previous = snapshot

        var handled: Set<UIPress> = []

        for press in presses {
            guard let usage = usage(for: press) else { continue }

            pressedUsages.insert(usage)
            handled.insert(press)
        }

        publishIfChanged(previous: previous)

        return handled
    }

    @discardableResult func ended(_ presses: Set<UIPress>) -> Set<UIPress> {
        let previous = snapshot

        var handled: Set<UIPress> = []

        for press in presses {
            guard let usage = usage(for: press) else { continue }

            pressedUsages.remove(usage)
            handled.insert(press)
        }

        publishIfChanged(previous: previous)

        return handled
    }

    func cancelAll() {
        let previous = snapshot

        pressedUsages.removeAll()

        publishIfChanged(previous: previous)
    }

    func reset() { pressedUsages.removeAll() }
}
