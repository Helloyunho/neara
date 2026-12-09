//
//  DiagnosticsSettingsTab.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import SwiftUI

struct DiagnosticsSettingsTab: View {
    @Bindable var controller: HostController
    @Bindable var settings: HostSettings

    var body: some View {
        Form {
            Section {
                Toggle("Show diagnostics", isOn: $settings.showDiagnostics)
            } footer: {
                Text(
                    "Adds listener state, connection ID prefix, and applied display mode to the neara menu."
                ).font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
}
