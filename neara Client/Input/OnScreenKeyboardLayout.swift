//
//  OnScreenKeyboardLayout.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

struct OnScreenKey: Identifiable, Equatable, Sendable {
    // MARK: - Properties

    let action: OnScreenKeyAction
    let label: String

    let shiftedLabel: String?
    let width: Double

    var id: OnScreenKeyAction { action }

    var usage: UInt8? {
        if case .ordinary(let u) = action { return u }
        return nil
    }

    var isModifier: Bool {
        switch action {
        case .modifier, .fn: return true  // Fn gets modifier styling (like ⌘)
        case .ordinary: return false
        }
    }

    // MARK: - Initialization

    // 1) the "real" init: takes an action directly
    init(action: OnScreenKeyAction, label: String, shifted: String? = nil, width: Double = 1) {
        self.action = action
        self.label = label
        self.shiftedLabel = shifted
        self.width = width
    }

    // 2) your old usage init: turns a usage into an action, then calls #1
    init(_ usage: UInt8, _ label: String, shifted: String? = nil, width: Double = 1) {
        let action: OnScreenKeyAction =
            (0xE0...0xE7).contains(usage)
            ? .modifier(UInt8(1) << Int(usage - 0xE0)) : .ordinary(usage)
        self.init(action: action, label: label, shifted: shifted, width: width)
    }

    // MARK: - Methods

    // 3) the Fn shortcut, now with a body ✨
    static func fn(width: Double = 1) -> Self { Self(action: .fn, label: "fn", width: width) }
}

extension OnScreenKey {

    /// Legends for function keys that the host sends as
    /// media keys while Fn is up (see host FnKeyTranslator).
    static let mediaLegends: [UInt8: String] = [
        0x3A: "🔅",  // F1  brightness down
        0x3B: "🔆",  // F2  brightness up
        0x40: "⏮",  // F7  previous track
        0x41: "⏯",  // F8  play/pause
        0x42: "⏭",  // F9  next track
        0x43: "🔇",  // F10 mute
        0x44: "🔉",  // F11 volume down
        0x45: "🔊",  // F12 volume up
    ]

    func displayLabel(shifted: Bool, fn: Bool = false) -> String {
        if !fn, let usage, let media = Self.mediaLegends[usage] { return media }

        if let usage, (0x04...0x1D).contains(usage) {
            return shifted ? label.uppercased() : label.lowercased()
        }

        if shifted { return shiftedLabel ?? label }

        return label
    }
}

enum OnScreenKeyColumn: Equatable, Sendable {

    case key(OnScreenKey)
    case stack([OnScreenKey])

    var keys: [OnScreenKey] {
        switch self {
        case .key(let key): return [key]
        case .stack(let keys): return keys
        }
    }

    var width: Double { keys.map(\.width).max() ?? 0 }

    init(_ usage: UInt8, _ label: String, shifted: String? = nil, width: Double = 1) {
        self = .key(OnScreenKey(usage, label, shifted: shifted, width: width))
    }
}

struct OnScreenKeyboardLayout: Equatable, Sendable {
    static let ansi = Self(rows: [
        [
            .init(0x29, "Esc", width: 1.25), .init(0x35, "`", shifted: "~"),
            .init(0x1E, "1", shifted: "!"), .init(0x1F, "2", shifted: "@"),
            .init(0x20, "3", shifted: "#"), .init(0x21, "4", shifted: "$"),
            .init(0x22, "5", shifted: "%"), .init(0x23, "6", shifted: "^"),
            .init(0x24, "7", shifted: "&"), .init(0x25, "8", shifted: "*"),
            .init(0x26, "9", shifted: "("), .init(0x27, "0", shifted: ")"),
            .init(0x2D, "-", shifted: "_"), .init(0x2E, "=", shifted: "+"),
            .init(0x2A, "⌫", width: 1.5),
        ],
        [
            .init(0x2B, "Tab", width: 1.5), .init(0x14, "Q"), .init(0x1A, "W"), .init(0x08, "E"),
            .init(0x15, "R"), .init(0x17, "T"), .init(0x1C, "Y"), .init(0x18, "U"),
            .init(0x0C, "I"), .init(0x12, "O"), .init(0x13, "P"), .init(0x2F, "[", shifted: "{"),
            .init(0x30, "]", shifted: "}"), .init(0x31, "\\", shifted: "|", width: 1),
        ],
        [
            .init(0x39, "Caps", width: 1.75), .init(0x04, "A"), .init(0x16, "S"), .init(0x07, "D"),
            .init(0x09, "F"), .init(0x0A, "G"), .init(0x0B, "H"), .init(0x0D, "J"),
            .init(0x0E, "K"), .init(0x0F, "L"), .init(0x33, ";", shifted: ":"),
            .init(0x34, "'", shifted: "\""), .init(0x28, "Return", width: 1.75),
        ],
        [
            .init(0x1D, "Z"), .init(0x1B, "X"), .init(0x06, "C"), .init(0x19, "V"),
            .init(0x05, "B"), .init(0x11, "N"), .init(0x10, "M"), .init(0x36, ",", shifted: "<"),
            .init(0x37, ".", shifted: ">"), .init(0x38, "/", shifted: "?"),
        ],
        [
            .init(0x2C, "Space", width: 8), .init(0x50, "←"),
            .stack([.init(0x52, "↑"), .init(0x51, "↓")]), .init(0x4F, "→"),
        ],
    ])

    let rows: [[OnScreenKeyColumn]]
}

extension OnScreenKeyboardLayout {
    var keys: [OnScreenKey] { rows.flatMap { row in row.flatMap(\.keys) } }

    var isValid: Bool {
        guard rows.allSatisfy({ row in row.allSatisfy { !$0.keys.isEmpty } }) else { return false }

        var seen = Set<OnScreenKeyAction>()
        for key in keys {
            guard key.action.isValid,  // ordinary 0x04-0x65, single modifier bit, or fn
                !key.label.isEmpty, key.width.isFinite, key.width > 0,
                seen.insert(key.action).inserted  // no duplicate keys
            else { return false }
        }

        return true
    }
}

extension OnScreenKeyboardLayout {

    private static func makeMacLayout() -> Self {
        var rows = ansi.rows

        rows[3].insert(.init(0xE1, "⇧", width: 2.25), at: 0)

        rows[3].append(.init(0xE5, "⇧", width: 2.25))

        rows[4] = [
            .key(.fn()), .init(0xE0, "⌃", width: 1), .init(0xE2, "⌥", width: 1),
            .init(0xE3, "⌘", width: 1.25), .init(0x2C, "Space", width: 5),
            .init(0xE7, "⌘", width: 1.25), .init(0xE6, "⌥", width: 1), .init(0x50, "←"),
            .stack([.init(0x52, "↑"), .init(0x51, "↓")]), .init(0x4F, "→"),
        ]

        return Self(rows: rows)
    }

    static let mac = Self.makeMacLayout()
}

extension OnScreenKeyboardLayout {
    static var functionKeys: [OnScreenKey] {
        (0..<12).map { index in OnScreenKey(UInt8(0x3A + index), "F\(index + 1)", width: 1) }
    }

    static var macWithFunctionRow: OnScreenKeyboardLayout {
        var rows = mac.rows

        let escape = OnScreenKey(0x29, "esc", width: 1.5)

        // Move Escape from its existing position,
        // rather than creating duplicate HID identities.
        rows = rows.map { row in row.filter { column in !column.keys.contains { $0.usage == 0x29 } }
        }

        let functionRow =
            [OnScreenKeyColumn.key(escape)] + functionKeys.map { OnScreenKeyColumn.key($0) } + [
                OnScreenKeyColumn.key(.init(0xB8, "⏏"))
            ]

        rows.insert(functionRow, at: 0)

        return OnScreenKeyboardLayout(rows: rows)
    }
}
