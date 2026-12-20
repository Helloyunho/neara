//
//  MacIntents.swift
//  neara Client
//
//  Created by Helloyunho on 12/20/26.
//

import AppIntents

/// Starts a session with a paired Mac, from Shortcuts, Siri or Spotlight.
struct ConnectToMacIntent: AppIntent {
    // MARK: - Properties

    static let title: LocalizedStringResource = "Connect to Mac"
    static let description = IntentDescription("Starts a session with one of your paired Macs.")
    static let openAppWhenRun = true

    @Parameter(title: "Mac") var mac: MacEntity?

    static var parameterSummary: some ParameterSummary { Summary("Connect to \(\.$mac)") }

    // MARK: - Methods

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let controller = ClientController.shared

        controller.initializeIdentity()

        // With no Mac named, the most recently paired one is the likely choice.
        guard let fingerprint = mac?.fingerprint ?? controller.latestTrustedDevice?.fingerprint,
            let device = controller.trustedDeviceDirectory.device(fingerprint: fingerprint)
        else { return .result(dialog: "There's no paired Mac yet. Pair one in neara first.") }

        controller.openPairedMac(fingerprint: fingerprint, fallbackName: device.card.deviceName)

        return .result(dialog: "Connecting to \(device.card.deviceName)")
    }
}

/// Ends the current session and releases anything still held on the Mac.
struct DisconnectFromMacIntent: AppIntent {
    // MARK: - Properties

    static let title: LocalizedStringResource = "Disconnect from Mac"
    static let description = IntentDescription("Ends the current neara session.")

    // MARK: - Methods

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let controller = ClientController.shared

        guard controller.trustedConnectionState != .disconnected else {
            return .result(dialog: "You're not connected to a Mac.")
        }

        controller.disconnectSession()

        return .result(dialog: "Disconnected")
    }
}

struct NearaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ConnectToMacIntent(),
            phrases: [
                "Connect to my Mac with \(.applicationName)",
                "Connect to \(\.$mac) with \(.applicationName)",
                "Start \(.applicationName)",
            ], shortTitle: "Connect to Mac", systemImageName: "display")

        AppShortcut(
            intent: DisconnectFromMacIntent(),
            phrases: ["Disconnect \(.applicationName)", "Stop \(.applicationName)"],
            shortTitle: "Disconnect", systemImageName: "xmark.circle")
    }
}
