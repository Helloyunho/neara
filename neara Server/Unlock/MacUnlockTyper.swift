//
//  MacUnlockTyper.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import CoreHID
import Foundation
import IOKit.pwr_mgt
import os

/// Types the login password on the lock screen through a short-lived
/// virtual keyboard, independent of whether the session may send keys.
@MainActor final class MacUnlockTyper {
    // MARK: - Types

    enum TypingError: Error {
        case unsupportedCharacter
        case deviceFailure
    }

    // MARK: - Private Properties

    private static let keyInterval: Duration = .milliseconds(15)
    private static let wakeDelay: Duration = .milliseconds(800)

    private let delegate = KeyboardDeviceDelegate()
    private let fallbackPoster = CGEventKeyboardPoster()

    // MARK: - Private Methods

    private func declareUserActivity() {
        var assertionID = IOPMAssertionID(0)

        IOPMAssertionDeclareUserActivity(
            "neara Mac unlock" as CFString, kIOPMUserActiveLocal, &assertionID)
    }

    private func makeHIDKeyboard() async -> HIDVirtualDevice? {
        guard
            let keyboard = HIDVirtualDevice(
                properties: .init(
                    descriptor: SessionKeyboardReports.descriptor, vendorID: 0x1337,
                    productID: 0x0004, product: "Neara Unlock Keyboard", manufacturer: "Neara",
                    extraProperties: [:]))
        else { return nil }

        await keyboard.activate(delegate: delegate)

        return keyboard
    }

    // MARK: - Methods

    /// Wakes the display, taps Shift so the first real key is not
    /// swallowed by the wake-up, types the password and presses Return.
    func type(_ password: String) async throws {
        guard let snapshots = PasswordKeystrokes.snapshots(for: password) else {
            throw TypingError.unsupportedCharacter
        }

        let wake = [KeyboardInput(modifiers: PasswordKeystrokes.leftShift, keys: []), .released]
        let keyboard = await makeHIDKeyboard()

        func send(_ input: KeyboardInput) async throws {
            if let keyboard {
                guard let reports = SessionKeyboardReports.build(input) else {
                    throw TypingError.deviceFailure
                }

                try await keyboard.dispatchInputReport(data: reports.keyboard, timestamp: .now)
            } else {
                fallbackPoster.apply(input)
            }
        }

        declareUserActivity()

        do {
            for input in wake { try await send(input) }

            try await Task.sleep(for: Self.wakeDelay)

            for input in snapshots {
                try await send(input)
                try await Task.sleep(for: Self.keyInterval)
            }
        } catch {
            // Never leave a key held on the lock screen.
            try? await send(.released)
            fallbackPoster.releaseAll()

            throw error is TypingError ? error : TypingError.deviceFailure
        }

        fallbackPoster.releaseAll()
    }
}
