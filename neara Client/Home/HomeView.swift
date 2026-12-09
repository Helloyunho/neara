//
//  HomeView.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SwiftUI
import UIKit
import os

struct HomeView: View {
    // MARK: - Private Types

    private struct AddressEditTarget: Identifiable {
        let device: TrustedDevice

        var id: Data { device.fingerprint }
    }

    // MARK: - Private Properties

    private var onboardingPresentedBinding: Binding<Bool> {
        Binding(
            get: { !onboardingDone || showOnboarding },
            set: { isPresented in
                if !isPresented {
                    onboardingDone = true
                    showOnboarding = false
                }
            })
    }

    private var isSessionPresented: Bool {
        switch controller.clientSessionState {
        case .authorized, .awaitingSessionReady: return true
        default: return false
        }
    }

    private var sessionPresentedBinding: Binding<Bool> {
        Binding(
            get: { isSessionPresented },
            set: { _ in  // Dismissing happens only through controller session state.
            })
    }

    private var connectFlowBinding: Binding<Bool> {
        Binding(
            get: { controller.connectFlow != nil },
            set: { isPresented in
                if !isPresented, controller.connectFlow != nil { controller.cancelConnectFlow() }
            })
    }

    private var showPairingBanner: Bool {
        controller.isRingingDoorbell || (!showQRScanner && !controller.pairingStatus.isEmpty)
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            HomeStatusBanners(
                controller: controller, showDiagnostics: showDiagnostics,
                showPairingBanner: showPairingBanner
            ).padding(.horizontal, 20).padding(.top, 12)

            Spacer()

            VStack(spacing: 16) {
                StatusCardView(
                    status: FriendlyStatus(
                        title: String(localized: "No Macs yet"),
                        message:
                            String(
                                localized:
                                    "Open neara on your Mac, then tap it here when it appears, or add it by address."
                            ),
                        rawDetail: nil), showDetails: false)

                Button {
                    showAddMacSheet = true
                } label: {
                    Label("Add by address", systemImage: "plus")
                }.buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 4)
            }.padding(24)

            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(
            Color(uiColor: .systemGroupedBackground))
    }

    private var macGridView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HomeStatusBanners(
                    controller: controller, showDiagnostics: showDiagnostics,
                    showPairingBanner: showPairingBanner)

                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(controller.homeEntries) { entry in
                        MacCardView(
                            entry: entry, onTap: { controller.openMac(entry) },
                            onEditAddress: { fingerprint in
                                if let device = controller.trustedDeviceDirectory.device(
                                    fingerprint: fingerprint)
                                {
                                    addressEditTarget = AddressEditTarget(device: device)
                                }
                            },
                            onForget: { fingerprint in
                                devicePendingForget = controller.trustedDeviceDirectory.device(
                                    fingerprint: fingerprint)
                            }, onRemoveManual: { id in controller.removeManualMac(id: id) })
                    }
                }
            }.padding(20)
        }.background(Color(uiColor: .systemGroupedBackground))
    }

    // MARK: - Properties

    @Bindable var controller: ClientController

    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("neara.onboarding.v1.done") private var onboardingDone = false

    @AppStorage("neara.showDiagnostics") private var showDiagnostics = false

    @State private var showOnboarding = false
    @State private var reopenOnboardingAfterSettings = false
    @State private var showAddMacSheet = false
    @State private var showSettingsSheet = false
    @State private var showQRScanner = false

    @State private var addressEditTarget: AddressEditTarget?
    @State private var devicePendingForget: TrustedDevice?

    private let gridColumns = [GridItem(.adaptive(minimum: 220), spacing: 16)]

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Group { if controller.homeEntries.isEmpty { emptyStateView } else { macGridView } }
                .navigationTitle("neara").toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            showAddMacSheet = true
                        } label: {
                            Image(systemName: "plus")
                        }.accessibilityLabel("Add Mac by address")

                        Button {
                            showSettingsSheet = true
                        } label: {
                            Image(systemName: "gearshape")
                        }.accessibilityLabel("Settings")
                    }
                }.sheet(isPresented: $showAddMacSheet) {
                    AddMacSheet(mode: .add, onAdd: { mac in controller.addManualMac(mac) })
                }.sheet(item: $addressEditTarget) { target in
                    AddMacSheet(
                        mode: .editAddress(device: target.device),
                        onUpdateAddress: { fingerprint, host, port in
                            controller.updateAddress(
                                fingerprint: fingerprint, host: host, port: port)
                        })
                }.sheet(
                    isPresented: $showSettingsSheet,
                    onDismiss: {
                        if reopenOnboardingAfterSettings {
                            reopenOnboardingAfterSettings = false
                            showOnboarding = true
                        }
                    }
                ) {
                    ClientSettingsView(
                        controller: controller,
                        onShowOnboarding: { reopenOnboardingAfterSettings = true })
                }.sheet(isPresented: $showQRScanner) { PairingScannerSheet(controller: controller) }
                .sheet(isPresented: connectFlowBinding) {
                    if let flow = controller.connectFlow {
                        ConnectFlowView(
                            flow: flow, routeDescription: controller.connectionRouteDescription,
                            onCancel: { controller.cancelConnectFlow() }
                        ).presentationDetents([.medium])
                    }
                }.confirmationDialog(
                    "Forget \(devicePendingForget?.card.deviceName ?? String(localized: "this Mac"))?",
                    isPresented: Binding(
                        get: { devicePendingForget != nil },
                        set: { isPresented in if !isPresented { devicePendingForget = nil } }),
                    titleVisibility: .visible
                ) {
                    Button("Forget this Mac", role: .destructive) {
                        if let device = devicePendingForget {
                            devicePendingForget = nil
                            controller.forgetTrustedDevice(fingerprint: device.fingerprint)
                        }
                    }

                    Button("Cancel", role: .cancel) { devicePendingForget = nil }
                } message: {
                    Text(
                        "This Mac will be disconnected if active. You will need to pair it again before reconnecting."
                    )
                }.fullScreenCover(isPresented: onboardingPresentedBinding) {
                    OnboardingView(controller: controller) {
                        onboardingDone = true
                        showOnboarding = false
                        controller.setSceneActive(scenePhase == .active)
                    }
                }
        }.background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea()).tint(.brand)
            .fullScreenCover(isPresented: sessionPresentedBinding) {
                SessionView(controller: controller).tint(.brand)
            }.task {
                controller.initializeIdentity()
                if onboardingDone { controller.setSceneActive(scenePhase == .active) }
            }.onChange(of: onboardingDone) { _, done in
                if done { controller.setSceneActive(scenePhase == .active) }
            }
            #if DEBUG
                // Debug only: pair from a code injected with
                // `simctl spawn <udid> defaults write xyz.helloyunho.neara-client
                // neara.debug.pairingCode "<code>"` (the Simulator has no camera).
                .task {
                    let key = "neara.debug.pairingCode"
                    guard let code = UserDefaults.standard.string(forKey: key) else { return }
                    UserDefaults.standard.removeObject(forKey: key)

                    for _ in 0..<20 {
                        if controller.acceptPairingCode(code) {
                            NearaLog.app.debug("Pairing with injected debug code")
                            controller.requestPairing()
                            return
                        }
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    NearaLog.app.warning("Injected debug pairing code was not accepted")
                }
            #endif
            .onChange(of: controller.shouldPresentQRScanner) { _, shouldPresent in

                guard shouldPresent else { return }

                showQRScanner = true
                controller.shouldPresentQRScanner = false
            }.onChange(of: scenePhase) { _, phase in
                if onboardingDone { controller.setSceneActive(phase == .active) }

                if phase != .active {
                    controller.releaseRemoteTouches()
                    controller.releaseRemoteKeys()
                    controller.releaseRemoteGamepads()
                }

                if phase == .background {
                    controller.suspendAudioPipeline()
                } else if phase == .active {
                    controller.resumeAudioPipeline()
                }
            }
    }
}
