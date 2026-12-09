//
//  PairingScannerSheet.swift
//  neara Client
//

import Foundation
import SwiftUI
import UIKit

struct PairingScannerSheet: View {
    // MARK: - Private Properties

    private var isPairingInProgress: Bool {
        controller.pairingAttemptID != nil || controller.provisionalRequestID != nil
    }

    private var hintText: String {
        controller.pairingScannerHint
            ?? String(localized: "Point your device at the pairing QR code on your Mac.")
    }

    private var shouldShowStatusLine: Bool {
        !controller.pairingStatus.isEmpty
            && controller.pairingStatus != controller.pairingScannerHint
    }

    private var scannerBodyView: some View {
        ZStack {
            QRScannerView { scannedString in
                didScanCode = true
                if controller.acceptPairingCode(scannedString) { controller.requestPairing() }
            }.id(scannerGeneration).ignoresSafeArea()

            #if DEBUG
                // Debug only: the Simulator has no camera, so accept the
                // pairing code from the `neara.debug.pairingCode` default
                // (written with `simctl spawn ... defaults write`), falling back
                // to the clipboard (Mac pairing window → "Copy pairing code").
                if !isPairingInProgress && !didScanCode {
                    VStack {
                        Button(String("Paste pairing code")) {  // Debug only, not localized.
                            let debugKey = "neara.debug.pairingCode"
                            let defaults = UserDefaults.standard
                            let injected = defaults.string(forKey: debugKey)
                            defaults.removeObject(forKey: debugKey)

                            guard let pasted = injected ?? UIPasteboard.general.string else {
                                return
                            }

                            didScanCode = true
                            if controller.acceptPairingCode(pasted) {
                                controller.requestPairing()
                            } else {
                                didScanCode = false
                            }
                        }.buttonStyle(.borderedProminent).padding(.top, 24)

                        Spacer()
                    }  // Above the full-screen status layer, which otherwise
                    // swallows the tap.
                    .zIndex(1)
                }
            #endif

            if !isPairingInProgress && !didScanCode {
                RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(
                    Color.brand.opacity(0.8), lineWidth: 2.5
                ).frame(width: 240, height: 240).allowsHitTesting(false).accessibilityHidden(true)
            }

            VStack {
                Spacer()

                VStack(spacing: 12) {
                    if isPairingInProgress {
//                        NearlingView(mood: .searching, size: 64)

                        HStack(spacing: 10) {
                            ProgressView()

                            Text(
                                controller.pairingStatus.isEmpty
                                    ? String(localized: "Pairing with your Mac...")
                                    : controller.pairingStatus
                            ).font(.headline).fontDesign(.rounded)
                        }
                    } else if didScanCode {
                        let failureStatus =
                            controller.pairingFriendlyStatus
                            ?? FriendlyStatus.make(
                                .other(raw: controller.pairingStatus),
                                raw: controller.pairingStatus.isEmpty
                                    ? nil : controller.pairingStatus)

                        StatusCardView(
                            status: failureStatus, showDetails: showDiagnostics, nearlingSize: 72)

                        Button("Scan again") {
                            didScanCode = false
                            controller.pairingFriendlyStatus = nil
                            scannerGeneration = UUID()
                        }.buttonStyle(.borderedProminent).controlSize(.regular)
                    } else {
                        Text(hintText).font(.callout).multilineTextAlignment(.center)
                            .foregroundStyle(.primary)

                        if shouldShowStatusLine {
                            Text(controller.pairingStatus).font(.subheadline.weight(.medium))
                                .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        }
                    }
                }.frame(maxWidth: 420).padding(20).background(
                    .regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                ).padding(.horizontal, 24).padding(.bottom, 28)
            }
        }
    }

    // MARK: - Private Methods

    private func pairingSuccessView(macName: String) -> some View {
        VStack(spacing: 24) {
            Spacer()

            StatusCardView(
                status: FriendlyStatus(
                    title: String(
                        localized: "Paired with \(macName)!",
                        comment: "The argument is the Mac's name."),
                    message: String(
                        localized: "Tap \(macName) on the home screen anytime to start a session.",
                        comment: "The argument is the Mac's name."),
                    rawDetail: nil), showDetails: false)

            Spacer()

            Button {
                dismiss()
            } label: {
                Text("Done").font(.headline).fontDesign(.rounded).frame(minWidth: 160)
            }.buttonStyle(.borderedProminent).controlSize(.large)
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(
            Color(uiColor: .systemBackground).ignoresSafeArea())
    }

    // MARK: - Properties

    @Bindable var controller: ClientController

    @Environment(\.dismiss) private var dismiss

    @AppStorage("neara.showDiagnostics") private var showDiagnostics = false

    @State private var scannerGeneration = UUID()
    @State private var didScanCode = false
    @State private var pairedMacName: String?

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Group {
                if let pairedMacName {
                    pairingSuccessView(macName: pairedMacName)
                } else {
                    scannerBodyView
                }
            }.navigationTitle("Pair a Mac").navigationBarTitleDisplayMode(.inline).toolbar {
                if pairedMacName == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }.onChange(of: controller.completedFinalization) { oldValue, newValue in
                if let finalization = newValue, newValue != oldValue {
                    let matchedName =
                        controller.trustedDeviceDirectory.device(
                            fingerprint: finalization.hostFingerprint)?.card.deviceName
                        ?? controller.latestTrustedDevice?.card.deviceName
                        ?? String(
                            localized: "your Mac",
                            comment: "Stands in for the Mac's name when it is unknown.")
                    pairedMacName = matchedName
                }
            }.onDisappear {
                if controller.pairingAttemptID != nil || controller.provisionalRequestID != nil
                    || controller.pendingInvitation != nil
                {
                    controller.cancelPairing()
                } else if controller.pendingManualPairingID != nil {
                    controller.pendingManualPairingID = nil
                    controller.pairingScannerHint = nil
                }
            }
        }.tint(.brand)
    }
}
