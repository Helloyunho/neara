//
//  AddMacSheet.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SwiftUI
import UIKit

struct AddMacSheet: View {
    // MARK: - Private Properties

    @Environment(\.dismiss) private var dismiss

    @State private var label: String
    @State private var host: String
    @State private var port: String
    @State private var validationError: String?

    private var navigationTitle: String {
        switch mode {
        case .add: return String(localized: "Add Mac")
        case .editAddress: return String(localized: "Edit address")
        }
    }

    private var confirmTitle: String {
        switch mode {
        case .add: return String(localized: "Add")
        case .editAddress: return String(localized: "Save")
        }
    }

    // MARK: - Private Methods

    private func submit() {
        validationError = nil

        switch mode {
        case .add:
            switch ManualMac.validated(label: label, host: host, port: port) {
            case .success(let manualMac):
                onAdd?(manualMac)
                dismiss()

            case .failure(let error): validationError = error.errorDescription
            }

        case .editAddress(let device):
            switch ManualMac.validated(label: device.card.deviceName, host: host, port: port) {
            case .success(let validated):
                onUpdateAddress?(device.fingerprint, validated.host, validated.port)
                dismiss()

            case .failure(let error): validationError = error.errorDescription
            }
        }
    }

    // MARK: - Types

    enum Mode {
        case add
        case editAddress(device: TrustedDevice)
    }

    // MARK: - Properties

    let mode: Mode

    var onAdd: ((ManualMac) -> Void)? = nil
    var onUpdateAddress: ((Data, String, UInt16) -> Void)? = nil

    var body: some View {
        NavigationStack {
            Form {
                switch mode {
                case .add:
                    Section("Name") {
                        TextField("My Mac (optional)", text: $label).autocorrectionDisabled()
                    }

                case .editAddress(let device):
                    Section("Mac") { LabeledContent("Name", value: device.card.deviceName) }
                }

                Section {
                    TextField("Host or IP address", text: $host).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().keyboardType(.URL)

                    TextField("Port (\(ManualMac.defaultPort))", text: $port).keyboardType(
                        .numberPad)
                } header: {
                    Text("Address")
                } footer: {
                    switch mode {
                    case .add:
                        Text(
                            "Enter your Mac's host name or IP address. Leave port blank to use \(ManualMac.defaultPort). You'll still pair using the QR code the first time."
                        )

                    case .editAddress:
                        Text(
                            "Used when your Mac isn't discovered on the local network. Leave port blank to use \(ManualMac.defaultPort)."
                        )
                    }
                }

                if let validationError {
                    Section {
                        Label(validationError, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red).font(.callout)
                    }
                }
            }.navigationTitle(navigationTitle).navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }

                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle) { submit() }.fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: - Initialization

    init(
        mode: Mode = .add, onAdd: ((ManualMac) -> Void)? = nil,
        onUpdateAddress: ((Data, String, UInt16) -> Void)? = nil
    ) {
        self.mode = mode
        self.onAdd = onAdd
        self.onUpdateAddress = onUpdateAddress

        switch mode {
        case .add:
            _label = State(initialValue: "")
            _host = State(initialValue: "")
            _port = State(initialValue: "")

        case .editAddress(let device):
            let existingHost = device.manualEndpoint?.host ?? device.card.host ?? ""
            let existingPort =
                device.manualEndpoint?.port ?? device.card.port ?? ManualMac.defaultPort

            _label = State(initialValue: device.card.deviceName)
            _host = State(initialValue: existingHost)
            _port = State(
                initialValue: existingPort == ManualMac.defaultPort ? "" : String(existingPort))
        }
    }
}
