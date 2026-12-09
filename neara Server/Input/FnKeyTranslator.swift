//
//  FnKeyTranslator.swift
//  neara
//
//  Created by Helloyunho on 12/4/26.
//
//  Host-side Fn key handling.
//
//  The shipping keyboard uses a standard HID identity,
//  so macOS does not apply its own Fn translation.
//  We reproduce MacBook behavior with standard usages:
//
//  Fn held:  ←/→ Home/End, ↑/↓ PgUp/PgDn,
//            ⌫ Forward Delete, F1-F12 stay F-keys.
//  Fn up:    F-keys with a standard consumer usage
//            become media keys (brightness, playback,
//            volume). F3-F6 have no standard
//            equivalent and stay F-keys.
//
//  Standalone Fn/Globe is not emulated.
//
import Foundation

enum FnKeyTranslator {
    // MARK: - Types

    struct Output: Equatable {
        let keys: Set<UInt8>
        let consumerUsages: Set<UInt16>
    }

    // MARK: - Properties

    static let navigationMap: [UInt8: UInt8] = [
        0x50: 0x4A,  // Left      -> Home
        0x4F: 0x4D,  // Right     -> End
        0x52: 0x4B,  // Up        -> Page Up
        0x51: 0x4E,  // Down      -> Page Down
        0x2A: 0x4C,  // Backspace -> Forward Delete
    ]

    /// Keyboard usage (F-key) -> Consumer page usage.
    static let mediaMap: [UInt8: UInt16] = [
        0x3A: 0x0070,  // F1  Display Brightness Decrement
        0x3B: 0x006F,  // F2  Display Brightness Increment
        0x3D: 0x02A0,  // F4  Launchpad / Apps (AC Desktop Show All Applications)
        0x40: 0x00B6,  // F7  Scan Previous Track
        0x41: 0x00CD,  // F8  Play/Pause
        0x42: 0x00B5,  // F9  Scan Next Track
        0x43: 0x00E2,  // F10 Mute
        0x44: 0x00EA,  // F11 Volume Decrement
        0x45: 0x00E9,  // F12 Volume Increment
    ]

    // MARK: - Methods

    static func translate(keys: Set<UInt8>, fnPressed: Bool) -> Output {
        if fnPressed {
            return Output(keys: Set(keys.map { navigationMap[$0] ?? $0 }), consumerUsages: [])
        }

        var ordinary: Set<UInt8> = []
        var consumer: Set<UInt16> = []

        for key in keys {
            if let media = mediaMap[key] { consumer.insert(media) } else { ordinary.insert(key) }
        }

        return Output(keys: ordinary, consumerUsages: consumer)
    }
}
