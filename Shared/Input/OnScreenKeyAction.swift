//
//  OnScreenKeyAction.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

enum OnScreenKeyAction: Equatable, Hashable, Sendable {

    case ordinary(UInt8)
    case modifier(UInt8)
    case fn

    var isValid: Bool {
        switch self {
        case .ordinary(let usage): return KeyboardInput.isSupportedUsage(usage)

        case .modifier(let mask): return mask.nonzeroBitCount == 1

        case .fn: return true
        }
    }
}

struct OnScreenKeyboardSnapshot: Equatable, Sendable {
    static let released = Self(keys: [], modifiers: 0)

    let keys: Set<UInt8>
    let modifiers: UInt8

    var fnPressed = false
}
