//
//  GeneralSettingsTab.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import SwiftUI

struct GeneralSettingsTab: View {
    @Environment(\.openWindow) private var openWindow

    @Bindable var settings: HostSettings

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
                Toggle("Show in Dock", isOn: $settings.showInDock)
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Allow multiple sessions", isOn: $settings.allowConcurrentSessions)

                    Text(
                        "Up to 4 devices at once. Each gets its own display. They share the Mac's keyboard focus and audio."
                    ).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                Button("Welcome...") {
                    openWindow(id: "welcome")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }.formStyle(.grouped).onAppear { settings.refreshLaunchAtLoginStatus() }
    }
}
