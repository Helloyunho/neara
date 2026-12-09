//
//  PasswordKeystrokes.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation

/// Turns a password into the keyboard snapshots that type it.
///
/// Uses USB HID usages on a US layout, so only printable ASCII is
/// representable; the Mac's lock screen must be on a Latin keyboard
/// layout for the characters to come out as typed.
enum PasswordKeystrokes {
    static let leftShift: UInt8 = 0x02
    static let returnUsage: UInt8 = 0x28

    private static let shiftedDigits = Array("!@#$%^&*()")

    private static let unshiftedPunctuation: [Character: UInt8] = [
        " ": 0x2C, "-": 0x2D, "=": 0x2E, "[": 0x2F, "]": 0x30, "\\": 0x31, ";": 0x33, "'": 0x34,
        "`": 0x35, ",": 0x36, ".": 0x37, "/": 0x38,
    ]

    private static let shiftedPunctuation: [Character: UInt8] = [
        "_": 0x2D, "+": 0x2E, "{": 0x2F, "}": 0x30, "|": 0x31, ":": 0x33, "\"": 0x34, "~": 0x35,
        "<": 0x36, ">": 0x37, "?": 0x38,
    ]

    /// The key and whether Shift must be held, or nil for a character
    /// that has no key on a US layout.
    static func key(for character: Character) -> (usage: UInt8, shifted: Bool)? {
        guard let ascii = character.asciiValue else { return nil }

        switch ascii {
        case UInt8(ascii: "a")...UInt8(ascii: "z"):
            return (0x04 + ascii - UInt8(ascii: "a"), false)

        case UInt8(ascii: "A")...UInt8(ascii: "Z"):
            return (0x04 + ascii - UInt8(ascii: "A"), true)

        case UInt8(ascii: "1")...UInt8(ascii: "9"): return (0x1E + ascii - UInt8(ascii: "1"), false)

        case UInt8(ascii: "0"): return (0x27, false)

        default:
            if let index = shiftedDigits.firstIndex(of: character) {
                return (0x1E + UInt8(index), true)
            }

            if let usage = unshiftedPunctuation[character] { return (usage, false) }

            if let usage = shiftedPunctuation[character] { return (usage, true) }

            return nil
        }
    }

    static func isTypable(_ password: String) -> Bool {
        !password.isEmpty && password.allSatisfy { key(for: $0) != nil }
    }

    /// Press then release for every character, ending with Return.
    /// Releasing between characters keeps repeated letters distinct.
    static func snapshots(for password: String) -> [KeyboardInput]? {
        guard isTypable(password) else { return nil }

        var snapshots: [KeyboardInput] = []

        for character in password {
            guard let key = key(for: character) else { return nil }

            snapshots.append(
                KeyboardInput(modifiers: key.shifted ? leftShift : 0, keys: [key.usage]))
            snapshots.append(.released)
        }

        snapshots.append(KeyboardInput(modifiers: 0, keys: [returnUsage]))
        snapshots.append(.released)

        return snapshots
    }
}
