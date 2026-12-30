//
//  UnlockSettingsTab.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import SwiftUI

struct UnlockSettingsTab: View {
    // MARK: - Private Properties

    @State private var isEnteringPassword = false
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var isEnabled: Bool { unlock.isPasswordStored }

    // MARK: - Private Methods

    private func message(for error: Error) -> String {
        switch error as? MacUnlockManager.SetupError {
        case .authenticationFailed:
            return String(
                localized: "Authentication was cancelled or failed.",
                comment: "Mac unlock setup error.")
        case .unsupportedCharacters:
            return String(
                localized:
                    "The password can only contain letters, numbers and standard keyboard symbols.",
                comment: "Mac unlock setup error. Shown when the password has other characters.")
        case .incorrectPassword:
            return String(
                localized: "That is not this Mac's login password.",
                comment: "Mac unlock setup error.")
        case .storageFailed, nil:
            return String(
                localized: "The password could not be saved to the Keychain.",
                comment: "Mac unlock setup error.")
        }
    }

    private func savePassword() {
        guard !isWorking, !password.isEmpty else { return }

        let entered = password
        password = ""
        isWorking = true
        errorMessage = nil

        Task {
            defer { isWorking = false }

            do {
                try await unlock.storePassword(entered)
                isEnteringPassword = false
            } catch { errorMessage = message(for: error) }
        }
    }

    private func turnOff() {
        isWorking = true
        errorMessage = nil

        Task {
            defer { isWorking = false }

            do { try await unlock.removePassword() } catch { errorMessage = message(for: error) }
        }
    }

    private func startEnteringPassword() {
        errorMessage = nil
        password = ""
        isEnteringPassword = true
    }

    // MARK: - Properties

    let unlock: MacUnlockManager

    // MARK: - Body

    var body: some View {
        Form {
            Section {
                Toggle(
                    "Allow unlocking this Mac from your devices",
                    isOn: Binding(
                        get: { isEnabled },
                        set: { enable in if enable { startEnteringPassword() } else { turnOff() } })
                ).disabled(isWorking)

                Text(
                    "Your login password is kept in this Mac's Keychain. A device can use it only after it has been allowed to in Devices and passed Face ID or Touch ID on the device."
                ).font(.caption).foregroundStyle(.secondary)
            }

            if isEnabled && !isEnteringPassword {
                Section {
                    Button("Change password...") { startEnteringPassword() }
                        .disabled(isWorking)
                }
            }

            if isEnteringPassword {
                Section {
                    SecureField("Mac login password", text: $password)
                        .disabled(isWorking)
                        .onSubmit { savePassword() }

                    HStack {
                        Button("Cancel") {
                            password = ""
                            isEnteringPassword = false
                        }

                        Button("Save") { savePassword() }.buttonStyle(.borderedProminent)
                            .disabled(password.isEmpty || isWorking)
                    }
                } footer: {
                    Text(
                        "neara asks you to authenticate, then checks the password before saving it."
                    )
                }
            }

            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(Color.red) }
            }
        }.formStyle(.grouped)
    }
}
