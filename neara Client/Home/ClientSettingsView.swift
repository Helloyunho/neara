//
//  ClientSettingsView.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SwiftUI
import UIKit

struct ClientSettingsView: View {
    // MARK: - Private Properties

    private var deviceName: String { controller.localCard?.deviceName ?? "device" }

    // MARK: - Private Methods

    private func commitName() {
        guard controller.localCard != nil else { return }

        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != deviceName { controller.setDeviceName(trimmed) }
        nameDraft = deviceName
    }

    // MARK: - Properties

    @Bindable var controller: ClientController
    var onShowOnboarding: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    @AppStorage("neara.showDiagnostics") private var showDiagnostics = false

    private let buildInfo = NearaBuildInfo.current()

    @State private var nameDraft = ""
    @FocusState private var nameFieldFocused: Bool

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField("Name", text: $nameDraft).multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.sentences).autocorrectionDisabled()
                            .submitLabel(.done).focused($nameFieldFocused).onSubmit(commitName)
                            .disabled(controller.localCard == nil).accessibilityLabel("Device name")
                    }

                    if case .failed(let raw) = controller.identityState {
                        let status = FriendlyStatus.make(.identityFailed, raw: raw)
                        VStack(alignment: .leading, spacing: 6) {
                            Label(status.title, systemImage: "exclamationmark.shield")
                                .foregroundStyle(Color.red)

                            Text(status.message).font(.caption).foregroundStyle(.secondary)

                            if showDiagnostics, let rawDetail = status.rawDetail, !rawDetail.isEmpty
                            {
                                Text(rawDetail).font(.caption2.monospaced()).foregroundStyle(
                                    .secondary)
                            }

                            Button("Try again") { controller.retryIdentity() }
                        }.padding(.vertical, 2)
                    }
                } header: {
                    Text("This device")
                } footer: {
                    Text(
                        "Macs see this name when you pair. After renaming, pair again to update a Mac you've already paired with."
                    )
                }

                Section {
                    Toggle("Show connection details", isOn: $showDiagnostics)

                    Button("Show welcome again") {
                        onShowOnboarding?()
                        dismiss()
                    }
                } header: {
                    Text("Troubleshooting")
                } footer: {
                    Text(
                        "Shows technical details beneath connection messages when something goes wrong."
                    )
                }

                Section("About") {
                    LabeledContent("App", value: "neara")

                    LabeledContent("Version", value: "\(buildInfo.appVersion) (\(buildInfo.build))")

                    LabeledContent("Protocol", value: "v\(buildInfo.protocolVersion)")
                }
            }.navigationTitle("Settings").navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }.tint(.brand).onAppear { nameDraft = deviceName }.onChange(
            of: controller.localCard?.deviceName
        ) { _, name in if !nameFieldFocused, let name { nameDraft = name } }.onChange(
            of: nameFieldFocused
        ) { _, focused in if !focused { commitName() } }.onDisappear(perform: commitName)
    }
}
