//
//  MacPermissionStatus.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Observation
import UserNotifications

@MainActor @Observable final class MacPermissionStatus {
    // MARK: - Properties

    var screenRecording: Bool
    var accessibility: Bool
    var notifications: UNAuthorizationStatus = .notDetermined

    // MARK: - Initialization

    init() {
        self.screenRecording = CGPreflightScreenCaptureAccess()
        self.accessibility = AXIsProcessTrusted()
    }

    // MARK: - Methods

    func refresh() {
        screenRecording = CGPreflightScreenCaptureAccess()
        accessibility = AXIsProcessTrusted()

        guard Bundle.main.bundleURL.pathExtension == "app" else { return }

        Task { @MainActor [weak self] in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            self?.notifications = settings.authorizationStatus
        }
    }

    func requestScreenRecording() {
        let granted = CGRequestScreenCaptureAccess()
        screenRecording = granted || CGPreflightScreenCaptureAccess()

        if !screenRecording,
            let url = URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
            NSWorkspace.shared.open(url)
        }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        accessibility = AXIsProcessTrustedWithOptions(options)

        if !accessibility,
            let url = URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        {
            NSWorkspace.shared.open(url)
        }
    }

    func requestNotifications() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }

        Task { @MainActor [weak self] in
            guard let self else { return }

            let center = UNUserNotificationCenter.current()
            let current = await center.notificationSettings()
            self.notifications = current.authorizationStatus

            switch current.authorizationStatus {
            case .notDetermined:
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                let updated = await center.notificationSettings()
                self.notifications = updated.authorizationStatus

            case .denied:
                if let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.notifications")
                {
                    NSWorkspace.shared.open(url)
                }

            default: break
            }
        }
    }
}
