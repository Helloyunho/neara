//
//  HostSettingsView.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import SwiftUI

struct HostSettingsView: View {
    @Bindable var controller: HostController
    @Bindable var settings: HostSettings

    var body: some View {
        TabView {
            DevicesSettingsTab(controller: controller).tabItem {
                Label("Devices", systemImage: "ipad")
            }

            StreamingSettingsTab(controller: controller, settings: settings).tabItem {
                Label("Streaming", systemImage: "video")
            }

            UnlockSettingsTab(unlock: controller.macUnlock).tabItem {
                Label("Unlock", systemImage: "lock.open")
            }

            MicrophoneSettingsTab(driver: controller.microphoneDriver).tabItem {
                Label("Microphone", systemImage: "mic")
            }

            GeneralSettingsTab(settings: settings).tabItem { Label("General", systemImage: "gear") }

            DiagnosticsSettingsTab(controller: controller, settings: settings).tabItem {
                Label("Diagnostics", systemImage: "stethoscope")
            }
        }.frame(width: 560, height: 380)
    }
}
