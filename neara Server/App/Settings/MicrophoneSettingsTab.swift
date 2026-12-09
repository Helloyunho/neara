//
//  MicrophoneSettingsTab.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import SwiftUI

struct MicrophoneSettingsTab: View {
    // MARK: - Private Properties

    @State private var errorMessage: String?

    private var statusText: String {
        switch driver.status {
        case .installed:
            return String(
                localized: "Installed", comment: "Microphone driver status in Settings.")
        case .outdated:
            return String(
                localized: "Needs updating", comment: "Microphone driver status in Settings.")
        case .notInstalled:
            return String(
                localized: "Not installed", comment: "Microphone driver status in Settings.")
        case .unavailable:
            return String(
                localized: "Not included in this build",
                comment: "Microphone driver status in Settings.")
        }
    }

    // MARK: - Private Methods

    private func message(for error: Error) -> String? {
        switch error as? MicrophoneDriverInstaller.InstallError {
        case .cancelled: return nil
        case .driverMissingFromApp:
            return String(
                localized: "This copy of neara does not include the microphone driver.",
                comment: "Microphone driver install error.")
        case .failed(let reason):
            return String(
                localized: "The driver could not be changed: \(reason)",
                comment: "Microphone driver install error. The placeholder is the system's reason.")
        case nil:
            return String(
                localized: "The driver could not be changed.",
                comment: "Microphone driver install error.")
        }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        errorMessage = nil

        Task {
            do { try await operation() } catch { errorMessage = message(for: error) }
        }
    }

    // MARK: - Properties

    let driver: MicrophoneDriverInstaller

    // MARK: - Body

    var body: some View {
        Form {
            Section {
                LabeledContent("Driver", value: statusText)

                switch driver.status {
                case .notInstalled, .outdated:
                    Button(driver.status == .outdated ? "Update driver..." : "Install driver...") {
                        run { try await driver.install() }
                    }.disabled(driver.isWorking)

                case .installed:
                    Button("Remove driver...", role: .destructive) {
                        run { try await driver.uninstall() }
                    }.disabled(driver.isWorking)

                case .unavailable: EmptyView()
                }

                Text(
                    "The driver adds a \"neara Microphone\" input to this Mac. Choose it in any app to use a device's microphone. Installing asks for your administrator password and briefly restarts the Mac's audio."
                ).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Text(
                    "A device can send its microphone only after it has been allowed to in Devices."
                ).font(.caption).foregroundStyle(.secondary)
            }

            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(Color.red) }
            }
        }.formStyle(.grouped).onAppear { driver.refresh() }
    }
}
