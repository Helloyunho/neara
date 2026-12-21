import AppKit
import CoreGraphics
import Foundation
import SwiftUI

@MainActor final class HostAppDelegate: NSObject, NSApplicationDelegate {

    let settings: HostSettings
    let controller: HostController

    override init() {
        let settings = HostSettings()
        self.settings = settings
        self.controller = HostController(settings: settings)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.applyDockPolicy()
        controller.permissionPromptNotifier.configureDelegate()
        DisplayDimmer.shared.restoreLeftoverBrightness()
        controller.initializeIdentity()
        controller.ensureListening()
        controller.permissionStatus.refresh()

        let onboardingDone = UserDefaults.standard.bool(forKey: "neara.onboarding.v1.done")

        if !onboardingDone || !CGPreflightScreenCaptureAccess() {
            // Defer until SwiftUI mounts the MenuBarExtra label and its openWindow environment.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                self?.controller.shouldPresentWelcomeWindow = true
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        DisplayDimmer.shared.releaseAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main @MainActor struct MyApp: App {
    @NSApplicationDelegateAdaptor(HostAppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            HostMenuView(controller: appDelegate.controller, settings: appDelegate.settings)
        } label: {
            HostMenuBarLabel(controller: appDelegate.controller)
        }.menuBarExtraStyle(.window)

        Settings {
            HostSettingsView(controller: appDelegate.controller, settings: appDelegate.settings)
        }

        Window("Welcome to neara", id: "welcome") {
            WelcomeWindowView(
                permissionStatus: appDelegate.controller.permissionStatus,
                settings: appDelegate.settings)
        }.windowResizability(.contentSize)

        Window("Pair a new device", id: "pairing") {
            PairingWindowView(controller: appDelegate.controller)
        }.windowResizability(.contentSize)

        Window("Permission Request", id: "approval") {
            ApprovalWindowView(controller: appDelegate.controller)
        }.windowLevel(.floating).windowResizability(.contentSize)
    }
}

private struct HostMenuBarLabel: View {
    var controller: HostController

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Image(systemName: controller.status.symbolName).overlay(alignment: .topTrailing) {
            if controller.menuBarBadge.isVisible {
                Circle().fill(.red).frame(width: 6, height: 6).offset(x: 1, y: -1)
            }
        }.accessibilityLabel("neara").onChange(
            of: controller.shouldPresentWelcomeWindow, initial: true
        ) { _, shouldPresent in
            guard shouldPresent else { return }

            openWindow(id: "welcome")
            NSApp.activate(ignoringOtherApps: true)
            controller.shouldPresentWelcomeWindow = false
        }.onChange(of: controller.shouldPresentPairingWindow) { _, shouldPresent in
            guard shouldPresent else { return }

            openWindow(id: "pairing")
            NSApp.activate(ignoringOtherApps: true)
            controller.shouldPresentPairingWindow = false
        }.onChange(of: controller.approvalLedger.pending) { oldValue, newValue in
            if newValue.isEmpty {
                dismissWindow(id: "approval")
            } else if newValue.count > oldValue.count || newValue.last?.id != oldValue.last?.id {
                openWindow(id: "approval")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}
