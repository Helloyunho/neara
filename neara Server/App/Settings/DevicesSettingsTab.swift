//
//  DevicesSettingsTab.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SwiftUI

struct DevicesSettingsTab: View {
    // MARK: - Private Properties

    private var devices: [TrustedDevice] { controller.trustedDeviceDirectory.devices }
    private var selectedDevice: TrustedDevice? {
        if let selectedFingerprint,
            let match = devices.first(where: { $0.fingerprint == selectedFingerprint })
        {
            return match
        }

        return devices.first
    }

    // MARK: - Private Methods

    private func deviceListRow(for device: TrustedDevice) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(device.card.deviceName).font(.body.weight(.medium)).lineLimit(1)

                if liveSessionGrant(for: device) != nil {
                    inUseBadge(font: .caption2, horizontalPadding: 6)
                }
            }

            Text("Paired \(device.pairedAt.formatted(date: .abbreviated, time: .shortened))").font(
                .caption
            ).foregroundStyle(.secondary)
        }.padding(.vertical, 2)
    }

    private func deviceDetailView(for device: TrustedDevice) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(device.card.deviceName).font(.title3.weight(.semibold)).fontDesign(
                            .rounded)

                        if liveSessionGrant(for: device) != nil {
                            inUseBadge(font: .caption, horizontalPadding: 8)
                        }
                    }

                    Text(
                        "Paired \(device.pairedAt.formatted(date: .abbreviated, time: .shortened))"
                    ).font(.caption).foregroundStyle(.secondary)

                    if let liveGrant = liveSessionGrant(for: device) {
                        Text("Using now: \(capabilitySummary(liveGrant.grantedCapabilities))").font(
                            .callout
                        ).foregroundStyle(.secondary).padding(.top, 2)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 10) {
                    Text("Allowed permissions").font(.headline).fontDesign(.rounded)

                    Toggle("Video", isOn: .constant(true)).disabled(true).accessibilityLabel(
                        "Video permission, always enabled")

                    Toggle("Touch", isOn: savedGrantBinding(for: device, capability: .touchInput))

                    Toggle(
                        "Keyboard", isOn: savedGrantBinding(for: device, capability: .keyboardInput)
                    )

                    Toggle(
                        "Audio", isOn: savedGrantBinding(for: device, capability: .audioStreaming))

                    Toggle(
                        "Microphone", isOn: savedGrantBinding(for: device, capability: .microphone))

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(
                            "Clipboard", isOn: savedGrantBinding(for: device, capability: .clipboard))

                        Text("Copied text is shared both ways. Password manager copies are skipped.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(
                            "File transfer",
                            isOn: savedGrantBinding(for: device, capability: .fileTransfer))

                        Text("This device can send files to your Downloads folder.").font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(
                            "Game controller",
                            isOn: savedGrantBinding(for: device, capability: .gamepad))

                        Text("Controllers connected to this device act as gamepads on this Mac.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    unlockControls(for: device)
                }

                if let trustRemovalError = controller.trustRemovalError {
                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Label(
                            "Unable to remove trusted device", systemImage: "exclamationmark.shield"
                        ).foregroundStyle(Color.red)

                        Text(trustRemovalError).font(.caption).foregroundStyle(.secondary)

                        Button("Retry removal") { controller.retryPendingTrustRemoval() }.disabled(
                            controller.isRemovingTrust)
                    }
                }

                Divider()

                Button("Forget...", role: .destructive) { devicePendingForget = device }.disabled(
                    controller.isRemovingTrust)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }

    @ViewBuilder private func unlockControls(for device: TrustedDevice) -> some View {
        let isEnrolled =
            controller.trustedDeviceDirectory.device(fingerprint: device.fingerprint)?
            .unlockPublicKey != nil

        VStack(alignment: .leading, spacing: 4) {
            Toggle(
                "Unlock this Mac", isOn: savedGrantBinding(for: device, capability: .macUnlock))

            if !controller.macUnlock.isPasswordStored {
                Text("Turn on unlocking in the Unlock tab first.").font(.caption)
                    .foregroundStyle(.secondary)
            } else if isEnrolled {
                HStack(spacing: 8) {
                    Text("Face ID or Touch ID on this device is set up for unlocking.").font(
                        .caption
                    ).foregroundStyle(.secondary)

                    Button("Reset") { controller.resetUnlockKey(fingerprint: device.fingerprint) }
                        .controlSize(.small)
                }
            }
        }
    }

    private func inUseBadge(font: Font, horizontalPadding: CGFloat) -> some View {
        Text("In use now").font(font.weight(.semibold)).padding(.horizontal, horizontalPadding)
            .padding(.vertical, 2).background(Color.green.opacity(0.18), in: Capsule())
            .foregroundStyle(.green)
    }

    private func syncSelection() {
        if let selectedFingerprint,
            devices.contains(where: { $0.fingerprint == selectedFingerprint })
        {
            return
        }

        selectedFingerprint = devices.first?.fingerprint
    }

    private func savedGrantBinding(for device: TrustedDevice, capability: SessionCapabilities)
        -> Binding<Bool>
    {
        let fingerprint = device.fingerprint

        return Binding(
            get: {
                let current =
                    controller.trustedDeviceDirectory.device(fingerprint: fingerprint)?.savedGrant
                    ?? device.savedGrant

                return current.contains(capability)
            },
            set: { enabled in
                var next =
                    controller.trustedDeviceDirectory.device(fingerprint: fingerprint)?.savedGrant
                    ?? device.savedGrant
                next.insert(.videoStreaming)

                if enabled { next.insert(capability) } else { next.remove(capability) }

                controller.updateSavedGrant(next, for: fingerprint)
            })
    }

    private func liveSessionGrant(for device: TrustedDevice) -> SessionGrant? {
        controller.liveSessionGrant(for: device.fingerprint)
    }

    private func capabilitySummary(_ capabilities: SessionCapabilities) -> String {
        var names: [String] = []

        if capabilities.contains(.videoStreaming) {
            names.append(String(localized: "Video", comment: "Session permission name."))
        }
        if capabilities.contains(.touchInput) {
            names.append(String(localized: "Touch", comment: "Session permission name."))
        }
        if capabilities.contains(.keyboardInput) {
            names.append(String(localized: "Keyboard", comment: "Session permission name."))
        }
        if capabilities.contains(.audioStreaming) {
            names.append(String(localized: "Audio", comment: "Session permission name."))
        }
        if capabilities.contains(.microphone) {
            names.append(String(localized: "Microphone", comment: "Session permission name."))
        }
        if capabilities.contains(.gamepad) {
            names.append(String(localized: "Game controller", comment: "Session permission name."))
        }
        if capabilities.contains(.clipboard) {
            names.append(String(localized: "Clipboard", comment: "Session permission name."))
        }
        if capabilities.contains(.fileTransfer) {
            names.append(String(localized: "File transfer", comment: "Session permission name."))
        }
        if capabilities.contains(.macUnlock) {
            names.append(
                String(localized: "Unlock Mac", comment: "Session permission name."))
        }

        return names.isEmpty ? String(localized: "None") : names.joined(separator: ", ")
    }

    // MARK: - Properties

    @Bindable var controller: HostController

    @State private var selectedFingerprint: Data?
    @State private var devicePendingForget: TrustedDevice?

    // MARK: - Body

    var body: some View {
        Group {
            if devices.isEmpty {
                VStack(spacing: 8) {
//                    NearlingView(mood: .sleepy, size: 76)

                    Text("No trusted devices yet").font(.headline).fontDesign(.rounded)

                    Text("Choose \"Pair a new device...\" from the neara menu bar icon to pair one.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).padding()
            } else {
                HStack(spacing: 0) {
                    List(devices, id: \.fingerprint, selection: $selectedFingerprint) { device in
                        deviceListRow(for: device).tag(device.fingerprint)
                    }.listStyle(.sidebar).frame(width: 210)

                    Divider()

                    if let device = selectedDevice {
                        deviceDetailView(for: device)
                    } else {
                        Text("Select a device").foregroundStyle(.secondary).frame(
                            maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }.onAppear { syncSelection() }.onChange(of: devices.map(\.fingerprint)) { _, _ in
            syncSelection()
        }.confirmationDialog(
            "Forget \(devicePendingForget?.card.deviceName ?? String(localized: "device"))?",
            isPresented: Binding(
                get: { devicePendingForget != nil },
                set: { isPresented in if !isPresented { devicePendingForget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Forget", role: .destructive) {
                if let device = devicePendingForget {
                    devicePendingForget = nil
                    controller.forgetTrustedDevice(fingerprint: device.fingerprint)
                }
            }

            Button("Cancel", role: .cancel) { devicePendingForget = nil }
        } message: {
            Text(
                "neara will need to pair with \(devicePendingForget?.card.deviceName ?? String(localized: "this device")) again."
            )
        }
    }
}
