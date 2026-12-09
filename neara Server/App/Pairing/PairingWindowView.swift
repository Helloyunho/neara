//
//  PairingWindowView.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import SwiftUI

struct PairingWindowView: View {
    // MARK: - Private Properties

    private var qrCodeStep: some View {
        VStack(spacing: 12) {
            PairingQRCodeView(pairingString: controller.invitationString).frame(
                width: 240, height: 240)

            Text("Scan this code with neara on your device.").font(.subheadline).foregroundStyle(
                .secondary
            ).multilineTextAlignment(.center)

            #if DEBUG
                // Debug only: lets the iPad app in the Simulator (no camera)
                // pair through the shared clipboard.
                Button(String("Copy pairing code")) {  // Debug only, not localized.
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(controller.invitationString, forType: .string)
                }.controlSize(.small)
            #endif
        }
    }

    private var finalizingStep: some View {
        VStack(spacing: 12) {
//            NearlingView(mood: .searching, size: 80)

            ProgressView().controlSize(.small)

            Text(
                "Finishing pairing with \(controller.provisionalPeer?.deviceName ?? String(localized: "your device", comment: "Stands in for the device's name when it is unknown."))..."
            ).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(minHeight: 160)
    }

    private var startingStep: some View {
        VStack(spacing: 12) {
            ProgressView()

            Text("Preparing pairing code...").font(.subheadline).foregroundStyle(.secondary)
        }.frame(height: 160)
    }

    // MARK: - Private Methods

    private func pairedSuccessStep(deviceName: String) -> some View {
        VStack(spacing: 12) {
//            NearlingView(mood: .celebrating, size: 112)

            Text("Paired with \(deviceName)!").font(.title3.weight(.semibold)).fontDesign(.rounded)
                .multilineTextAlignment(.center)

            Text("You can connect from \(deviceName) anytime.").font(.subheadline).foregroundStyle(
                .secondary
            ).multilineTextAlignment(.center)
        }.padding(.vertical, 8)
    }

    private func approveDeviceStep(for request: PendingPairingRequest) -> some View {
        VStack(spacing: 12) {
//            NearlingView(mood: .waiting, size: 80)

            Text("New pairing request").font(.subheadline).foregroundStyle(.secondary)

            Text(request.clientCard.deviceName).font(.title3.weight(.semibold)).fontDesign(.rounded)

            Text("Would you like to pair this device?").foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("Reject request", role: .destructive) {
                    controller.rejectPairingRequest(requestID: request.requestID)
                }

                Button("Approve device") { controller.prepareApprovedConnection(for: request) }
                    .buttonStyle(.borderedProminent).disabled(
                        controller.provisionalRequestID != nil || controller.isPreparingConnection)
            }
        }
    }

    // MARK: - Properties

    @Bindable var controller: HostController

    @Environment(\.dismiss) private var dismiss

    @State private var hadActivePairing = false
    @State private var pairedDeviceName: String?

    // MARK: - Body

    var body: some View {
        VStack(spacing: 16) {
            if let pairedDeviceName {
                pairedSuccessStep(deviceName: pairedDeviceName)
            } else if let request = controller.pendingPairingRequest {
                approveDeviceStep(for: request)
            } else if controller.provisionalRequestID != nil || controller.isPreparingConnection {
                finalizingStep
            } else if !controller.invitationString.isEmpty {
                qrCodeStep
            } else {
                startingStep
            }

            if pairedDeviceName != nil {
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
            } else {
                Button("Cancel", role: .cancel) {
                    controller.cancelPairing()
                    dismiss()
                }
            }
        }.padding(24).frame(width: 340).onAppear {
            pairedDeviceName = nil
            if !controller.isPairingActive && controller.canStartPairing {
                controller.startPairing()
            }
            if controller.isPairingActive { hadActivePairing = true }
        }.onChange(of: controller.completedFinalization) { oldValue, newValue in
            if hadActivePairing, let finalization = newValue, newValue != oldValue {
                let name =
                    controller.trustedDeviceDirectory.device(
                        fingerprint: finalization.clientFingerprint)?.card.deviceName ?? controller
                    .latestTrustedDevice?.card.deviceName
                    ?? String(
                        localized: "your device",
                        comment: "Stands in for the device's name when it is unknown.")
                pairedDeviceName = name
            }
        }.onChange(of: controller.isPairingActive) { _, isActive in
            if isActive {
                hadActivePairing = true
            } else if hadActivePairing, pairedDeviceName == nil,
                controller.completedFinalization == nil
            {
                dismiss()
            }
        }.onDisappear { if controller.isPairingActive { controller.cancelPairing() } }
    }
}
