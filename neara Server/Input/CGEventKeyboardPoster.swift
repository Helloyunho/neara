//
//  CGEventKeyboardPoster.swift
//  neara Server
//
//  Created by Helloyunho on 12/7/26.
//

import AppKit
import CoreGraphics
import Foundation
import os

/// CoreGraphics `CGEvent` fallback keyboard backend used when CoreHID
/// virtual keyboard is unavailable (e.g., builds without the restricted
/// `com.apple.developer.hid.virtual.device` entitlement).
@MainActor final class CGEventKeyboardPoster {
    // MARK: - Private Properties

    private static let hidUsageToKeyCode: [UInt8: CGKeyCode] = [
        // Letters A-Z
        0x04: 0x00, 0x05: 0x0B, 0x06: 0x08, 0x07: 0x02, 0x08: 0x0E, 0x09: 0x03,
        0x0A: 0x05, 0x0B: 0x04, 0x0C: 0x22, 0x0D: 0x26, 0x0E: 0x28, 0x0F: 0x25,
        0x10: 0x2E, 0x11: 0x2D, 0x12: 0x1F, 0x13: 0x23, 0x14: 0x0C, 0x15: 0x0F,
        0x16: 0x01, 0x17: 0x11, 0x18: 0x20, 0x19: 0x09, 0x1A: 0x0D, 0x1B: 0x07,
        0x1C: 0x10, 0x1D: 0x06,
        // Digits 1-9, 0
        0x1E: 0x12, 0x1F: 0x13, 0x20: 0x14, 0x21: 0x15, 0x22: 0x17,
        0x23: 0x16, 0x24: 0x1A, 0x25: 0x1C, 0x26: 0x19, 0x27: 0x1D,
        // Control & whitespace
        0x28: 0x24,  // Return
        0x29: 0x35,  // Escape
        0x2A: 0x33,  // Delete (Backspace)
        0x2B: 0x30,  // Tab
        0x2C: 0x31,  // Space
        // Punctuation
        0x2D: 0x1B,  // -
        0x2E: 0x18,  // =
        0x2F: 0x21,  // [
        0x30: 0x1E,  // ]
        0x31: 0x2A,  // \
        0x33: 0x29,  // ;
        0x34: 0x27,  // '
        0x35: 0x32,  // `
        0x36: 0x2B,  // ,
        0x37: 0x2F,  // .
        0x38: 0x2C,  // /
        0x39: 0x39,  // Caps Lock
        // Function keys F1-F12
        0x3A: 0x7A, 0x3B: 0x78, 0x3C: 0x63, 0x3D: 0x76, 0x3E: 0x60, 0x3F: 0x61,
        0x40: 0x62, 0x41: 0x64, 0x42: 0x65, 0x43: 0x6D, 0x44: 0x67, 0x45: 0x6F,
        // Navigation
        0x4A: 0x73,  // Home
        0x4B: 0x74,  // Page Up
        0x4C: 0x75,  // Forward Delete
        0x4D: 0x77,  // End
        0x4E: 0x79,  // Page Down
        0x4F: 0x7C,  // Right Arrow
        0x50: 0x7B,  // Left Arrow
        0x51: 0x7D,  // Down Arrow
        0x52: 0x7E,  // Up Arrow
    ]

    /// HID modifier bit -> (macOS virtual key code, CGEventFlags bit).
    private static let modifierEntries: [(bit: UInt8, keyCode: CGKeyCode, flag: CGEventFlags)] = [
        (1 << 0, 0x3B, .maskControl),  // Left Control
        (1 << 1, 0x38, .maskShift),  // Left Shift
        (1 << 2, 0x3A, .maskAlternate),  // Left Option
        (1 << 3, 0x37, .maskCommand),  // Left Command
        (1 << 4, 0x3E, .maskControl),  // Right Control
        (1 << 5, 0x3C, .maskShift),  // Right Shift
        (1 << 6, 0x3D, .maskAlternate),  // Right Option
        (1 << 7, 0x36, .maskCommand),  // Right Command
    ]

    /// USB HID Consumer Page usage -> NX_KEYTYPE_* constant for NX_SYSDEFINED events.
    private static let consumerToNXKeyType: [UInt16: Int32] = [
        0x006F: 2,  // Brightness Up (NX_KEYTYPE_BRIGHTNESS_UP)
        0x0070: 3,  // Brightness Down (NX_KEYTYPE_BRIGHTNESS_DOWN)
        0x00B5: 17,  // Next Track (NX_KEYTYPE_NEXT)
        0x00B6: 18,  // Previous Track (NX_KEYTYPE_PREVIOUS)
        0x00CD: 16,  // Play / Pause (NX_KEYTYPE_PLAY)
        0x00E2: 7,  // Mute (NX_KEYTYPE_MUTE)
        0x00E9: 0,  // Volume Up (NX_KEYTYPE_SOUND_UP)
        0x00EA: 1,  // Volume Down (NX_KEYTYPE_SOUND_DOWN)
    ]

    private let eventSource = CGEventSource(stateID: .hidSystemState)

    private var hasPostAccess = false
    private var hasRequestedAccess = false
    private var heldModifiers: UInt8 = 0
    private var heldKeys: Set<UInt8> = []
    private var heldConsumerUsage: UInt16?

    // MARK: - Private Methods

    private static func cgFlags(for modifierMask: UInt8) -> CGEventFlags {
        var flags: CGEventFlags = []
        for entry in modifierEntries where modifierMask & entry.bit != 0 {
            flags.insert(entry.flag)
        }
        return flags
    }

    private func ensurePostAccess() -> Bool {
        if hasPostAccess { return true }
        if CGPreflightPostEventAccess() {
            hasPostAccess = true
            return true
        }
        if !hasRequestedAccess {
            hasRequestedAccess = true
            CGRequestPostEventAccess()
            NearaLog.input.warning("Accessibility permission required for keyboard fallback")
        }
        return false
    }

    private func postKey(keyCode: CGKeyCode, keyDown: Bool, flags: CGEventFlags) {
        guard
            let event = CGEvent(
                keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: keyDown)
        else { return }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }

    private func postFlagsChanged(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard
            let event = CGEvent(
                keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: true)
        else { return }
        event.type = .flagsChanged
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }

    private func openLaunchpadFallback() {
        let candidates = [
            "/System/Applications/Apps.app",
            "/System/Applications/Launchpad.app",
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            NSWorkspace.shared.openApplication(
                at: url, configuration: NSWorkspace.OpenConfiguration())
            return
        }
    }

    private func postMediaKey(nxKeyType: Int32, keyDown: Bool) {
        let keyState: Int32 = keyDown ? 0x0A : 0x0B
        let data1 = Int((nxKeyType << 16) | (keyState << 8))
        guard
            let nsEvent = NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(keyState << 8)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1),
            let cgEvent = nsEvent.cgEvent
        else { return }
        cgEvent.post(tap: .cghidEventTap)
    }

    // MARK: - Methods

    static func keyCode(forHIDUsage usage: UInt8) -> CGKeyCode? {
        hidUsageToKeyCode[usage]
    }

    func apply(_ input: KeyboardInput) {
        guard ensurePostAccess(), input.isValid else { return }

        let translated = FnKeyTranslator.translate(keys: input.keys, fnPressed: input.fnPressed)
        let newModifiers = input.modifiers
        let newKeys = translated.keys
        let newConsumer = translated.consumerUsages.min()

        // Release keys no longer held.
        let releasedKeys = heldKeys.subtracting(newKeys).sorted()
        let currentFlags = Self.cgFlags(for: heldModifiers)
        for usage in releasedKeys {
            if let keyCode = Self.hidUsageToKeyCode[usage] {
                postKey(keyCode: keyCode, keyDown: false, flags: currentFlags)
            }
        }

        // Release previous media key if changed.
        if let oldConsumer = heldConsumerUsage, oldConsumer != newConsumer,
            let nxKey = Self.consumerToNXKeyType[oldConsumer]
        {
            postMediaKey(nxKeyType: nxKey, keyDown: false)
        }

        // Update modifiers.
        if newModifiers != heldModifiers {
            let changed = heldModifiers ^ newModifiers
            let updatedFlags = Self.cgFlags(for: newModifiers)
            for entry in Self.modifierEntries where changed & entry.bit != 0 {
                postFlagsChanged(keyCode: entry.keyCode, flags: updatedFlags)
            }
            heldModifiers = newModifiers
        }

        // Press newly pressed keys.
        let pressedKeys = newKeys.subtracting(heldKeys).sorted()
        let activeFlags = Self.cgFlags(for: heldModifiers)
        for usage in pressedKeys {
            if let keyCode = Self.hidUsageToKeyCode[usage] {
                postKey(keyCode: keyCode, keyDown: true, flags: activeFlags)
            }
        }

        // Press new media key if changed.
        if let consumer = newConsumer, consumer != heldConsumerUsage {
            if let nxKey = Self.consumerToNXKeyType[consumer] {
                postMediaKey(nxKeyType: nxKey, keyDown: true)
            } else if consumer == 0x02A0 {
                openLaunchpadFallback()
            }
        }

        heldKeys = newKeys
        heldConsumerUsage = newConsumer
    }

    func releaseAll() {
        guard !heldKeys.isEmpty || heldModifiers != 0 || heldConsumerUsage != nil else { return }
        apply(.released)
        heldKeys.removeAll()
        heldModifiers = 0
        heldConsumerUsage = nil
    }
}
