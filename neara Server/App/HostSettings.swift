//
//  HostSettings.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import AppKit
import Foundation
import Observation
import ServiceManagement
import os

@MainActor @Observable final class HostSettings {
    // MARK: - Private Properties

    private static let showInDockKey = "neara.host.showInDock"
    private static let autoCreateVirtualDisplayKey = "neara.host.autoCreateVirtualDisplay"
    private static let maximumBitRateKey = "neara.host.maximumBitRate"
    private static let showDiagnosticsKey = "neara.host.showDiagnostics"
    private static let allowConcurrentSessionsKey = "neara.allowConcurrentSessions"

    @ObservationIgnored private let defaults: UserDefaults

    @ObservationIgnored private var isSyncingLaunchAtLogin = false

    // MARK: - Private Methods

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }

            NearaLog.app.info("Launch at login set to \(enabled, privacy: .public)")
        } catch {
            NearaLog.app.error(
                "Failed to update launch at login: \(String(describing: error), privacy: .public)")
        }

        refreshLaunchAtLoginStatus()
    }

    // MARK: - Properties

    static let defaultMaximumBitRate = 50_000_000

    var launchAtLogin: Bool {
        didSet {
            guard !isSyncingLaunchAtLogin, launchAtLogin != oldValue else { return }

            applyLaunchAtLogin(launchAtLogin)
        }
    }
    var showInDock: Bool {
        didSet {
            defaults.set(showInDock, forKey: Self.showInDockKey)

            applyDockPolicy()
        }
    }

    var autoCreateVirtualDisplay: Bool {
        didSet { defaults.set(autoCreateVirtualDisplay, forKey: Self.autoCreateVirtualDisplayKey) }
    }

    var maximumBitRate: Int {
        didSet {
            let clamped = max(AdaptiveBitrateController.minimumBitRate, maximumBitRate)

            if maximumBitRate != clamped {
                maximumBitRate = clamped
                return
            }

            defaults.set(maximumBitRate, forKey: Self.maximumBitRateKey)
        }
    }

    var showDiagnostics: Bool {
        didSet { defaults.set(showDiagnostics, forKey: Self.showDiagnosticsKey) }
    }

    var allowConcurrentSessions: Bool {
        didSet { defaults.set(allowConcurrentSessions, forKey: Self.allowConcurrentSessionsKey) }
    }

    // MARK: - Initialization

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if defaults.object(forKey: Self.showInDockKey) != nil {
            self.showInDock = defaults.bool(forKey: Self.showInDockKey)
        } else {
            self.showInDock = false
        }

        self.autoCreateVirtualDisplay = defaults.bool(forKey: Self.autoCreateVirtualDisplayKey)
        self.showDiagnostics = defaults.bool(forKey: Self.showDiagnosticsKey)
        self.allowConcurrentSessions = defaults.bool(forKey: Self.allowConcurrentSessionsKey)

        if defaults.object(forKey: Self.maximumBitRateKey) != nil {
            let stored = defaults.integer(forKey: Self.maximumBitRateKey)
            self.maximumBitRate = max(AdaptiveBitrateController.minimumBitRate, stored)
        } else {
            self.maximumBitRate = Self.defaultMaximumBitRate
        }

        self.launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Methods

    func refreshLaunchAtLoginStatus() {
        let actual = SMAppService.mainApp.status == .enabled

        guard launchAtLogin != actual else { return }

        isSyncingLaunchAtLogin = true
        launchAtLogin = actual
        isSyncingLaunchAtLogin = false
    }

    func applyDockPolicy() {
        guard let app = NSApp else { return }

        let policy: NSApplication.ActivationPolicy = showInDock ? .regular : .accessory

        app.setActivationPolicy(policy)
    }
}
