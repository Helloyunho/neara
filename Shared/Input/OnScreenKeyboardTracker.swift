//
//  OnScreenKeyboardTracker.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

struct OnScreenKeyboardTracker<TouchID: Hashable> {
    // MARK: - Private Properties

    private var owners: [TouchID: OnScreenKeyAction] = [:]

    // MARK: - Properties

    var pressedKeys: Set<UInt8> {
        Set(
            owners.values.compactMap {
                guard case .ordinary(let usage) = $0 else { return nil }

                return usage
            }
        )
    }

    var pressedModifiers: UInt8 {
        owners.values.reduce(UInt8.zero) { mask, action in
            guard case .modifier(let bit) = action else { return mask }

            return mask | bit
        }
    }

    var pressedFn: Bool { owners.values.contains(.fn) }

    var snapshot: OnScreenKeyboardSnapshot {
        .init(keys: pressedKeys, modifiers: pressedModifiers, fnPressed: pressedFn)
    }

    var activeTouchCount: Int { owners.count }

    // MARK: - Methods

    @discardableResult mutating func begin(_ touch: TouchID, action: OnScreenKeyAction) -> Bool {
        guard owners[touch] == nil, action.isValid else { return false }

        owners[touch] = action
        return true
    }

    @discardableResult mutating func begin(_ touch: TouchID, usage: UInt8) -> Bool {
        begin(touch, action: .ordinary(usage))
    }

    @discardableResult mutating func end(_ touch: TouchID) -> Bool {
        owners.removeValue(forKey: touch) != nil
    }

    mutating func reset() { owners.removeAll() }
}
