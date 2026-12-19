//
//  MacUnlockManager.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import Observation
import os

/// Owns the Mac side of unlocking: the stored login password, the lock
/// state, and typing the password when an authorized request arrives.
///
/// Unlocking is on exactly when a password is stored, so there is no
/// separate switch that could disagree with the Keychain.
@MainActor @Observable final class MacUnlockManager {
    // MARK: - Types

    enum SetupError: Error {
        case authenticationFailed
        case unsupportedCharacters
        case incorrectPassword
        case storageFailed
    }

    // MARK: - Private Properties

    @ObservationIgnored private let typer = MacUnlockTyper()
    @ObservationIgnored private var isTyping = false

    // MARK: - Properties

    let lockMonitor = MacLockMonitor()

    private(set) var isPasswordStored = MacUnlockPasswordStore.isStored

    /// Called when the lock state or the stored-password state changes.
    @ObservationIgnored var onStateChanged: (() -> Void)?

    var isLocked: Bool { lockMonitor.isLocked }

    // MARK: - Initialization

    init() { lockMonitor.onChange = { [weak self] in self?.onStateChanged?() } }

    // MARK: - Methods

    /// Stores the login password after the owner authenticates and the
    /// password is confirmed correct. Replaces any password already stored.
    func storePassword(_ password: String) async throws {
        guard PasswordKeystrokes.isTypable(password) else { throw SetupError.unsupportedCharacters }

        guard
            await MacOwnerVerification.authenticateOwner(
                reason: String(
                    localized: "Allow your device to unlock this Mac",
                    comment: "System authentication prompt shown before storing the Mac password."
                ))
        else { throw SetupError.authenticationFailed }

        guard await MacOwnerVerification.isLoginPassword(password) else {
            throw SetupError.incorrectPassword
        }

        do { try MacUnlockPasswordStore.save(Data(password.utf8)) } catch {
            NearaLog.session.error("Mac unlock password could not be stored")
            throw SetupError.storageFailed
        }

        isPasswordStored = true
        onStateChanged?()

        NearaLog.session.info("Mac unlock enabled")
    }

    func removePassword() async throws {
        guard
            await MacOwnerVerification.authenticateOwner(
                reason: String(
                    localized: "Stop allowing your device to unlock this Mac",
                    comment: "System authentication prompt shown before removing the Mac password."
                ))
        else { throw SetupError.authenticationFailed }

        do { try MacUnlockPasswordStore.delete() } catch { throw SetupError.storageFailed }

        isPasswordStored = false
        onStateChanged?()

        NearaLog.session.info("Mac unlock disabled")
    }

    /// Types the stored password if the Mac is locked and nothing else
    /// is already typing it. The password exists in memory only for
    /// the duration of this call.
    func unlock() async -> MacUnlockOutcome {
        guard isPasswordStored else { return .notAllowed }
        guard isLocked else { return .notLocked }
        guard !isTyping else { return .rateLimited }

        isTyping = true
        defer { isTyping = false }

        do {
            let stored = try MacUnlockPasswordStore.load()

            guard let password = String(data: stored, encoding: .utf8) else {
                return .typingFailed
            }

            try await typer.type(password)

            // Success is the Mac reporting unlocked, not the typing finishing:
            // the lock screen may have rejected the password or a layout mismatch.
            for _ in 0..<20 where isLocked { try await Task.sleep(for: .milliseconds(200)) }

            guard !isLocked else {
                NearaLog.session.warning("Mac unlock: password typed but the Mac stayed locked")
                return .typingFailed
            }

            return .unlocked
        } catch {
            NearaLog.session.error("Mac unlock failed to type")
            return .typingFailed
        }
    }
}
