//
//  HostMenuView.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import SwiftUI

struct HostMenuView: View {
    // MARK: - Private Properties

    private var statusHeader: some View {
        HStack(spacing: 8) {
            //            NearlingView(mood: controller.status.nearlingMood, size: 34)

            Text(controller.status.title).font(.headline).fontDesign(.rounded).foregroundStyle(
                statusAccentColor
            ).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var activeSessionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(controller.activeSessionPeers) { peer in activeSessionRow(for: peer) }
        }
    }

    private var screenRecordingWarningButton: some View {
        Button {
            openWindow(id: "welcome")
            NSApp.activate(ignoringOtherApps: true)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.red)
                    .accessibilityHidden(true)

                Text("Screen Recording is off").font(.callout.weight(.medium)).foregroundStyle(
                    Color.red)

                Spacer(minLength: 4)

                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.bordered).accessibilityLabel("Screen Recording is off").accessibilityHint(
            "Opens the Welcome window to turn on Screen Recording.")
    }

    private var pendingApprovalsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(controller.approvalLedger.pending) { approval in
                Button {
                    openWindow(id: "approval")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(.orange).frame(width: 7, height: 7).accessibilityHidden(true)

                        Text(pendingApprovalTitle(for: approval)).lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(
                            .secondary
                        ).accessibilityHidden(true)
                    }
                }.buttonStyle(.bordered).accessibilityLabel(pendingApprovalTitle(for: approval))
                    .accessibilityHint("Opens the approval window.")
            }
        }
    }

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Diagnostics").font(.caption.weight(.semibold)).foregroundStyle(.secondary)

            Text("Listener: \(String(describing: controller.trustedConnectionState))").font(
                .caption.monospaced()
            ).foregroundStyle(.secondary)

            Text("Peers: \(controller.peers.count) (\(controller.activeSessions.count) active)")
                .font(.caption.monospaced()).foregroundStyle(.secondary)

            Text("Connection: \(connectionIDPrefix)").font(.caption.monospaced()).foregroundStyle(
                .secondary)

            Text("Mode: \(controller.appliedModeSummary ?? String(localized: "None"))").font(
                .caption.monospaced()
            )
            .foregroundStyle(.secondary)
        }
    }

    private var statusAccentColor: Color {
        switch controller.status {
        case .failed: return Color.red
        case .inSession: return Color.accentColor
        case .connected: return Color.green
        default: return .primary
        }
    }

    private var connectionIDPrefix: String {
        let activePeers = controller.activeSessionPeers
        if !activePeers.isEmpty {
            return activePeers.map { String($0.connectionID.uuidString.prefix(8)) }.joined(
                separator: ", ")
        }

        guard let id = controller.activeAuthenticatedConnectionID else {
            return String(localized: "None")
        }
        return String(id.uuidString.prefix(8))
    }

    // MARK: - Private Methods

    private func pickFilesToSend(to peer: HostPeer) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Send")

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            controller.sendFiles(panel.urls, to: peer)
        }
    }

    private func fileTransferStatusText(for item: HostFileSender.Item) -> String {
        switch item.phase {
        case .done: return String(localized: "Sent")
        case .waiting: return String(localized: "Waiting")
        case .sending:
            return ByteCountFormatter.string(
                fromByteCount: Int64(item.acknowledged), countStyle: .file)
        case .failed(.tooLarge): return String(localized: "Too big")
        case .failed(.busy): return String(localized: "Busy")
        case .failed(.unreadable): return String(localized: "Can't read")
        case .failed(.failed): return String(localized: "Failed")
        }
    }

    private func activeSessionRow(for peer: HostPeer) -> some View {
        let deviceName = sessionDeviceName(for: peer)
        let canSendFiles = peer.activeGrant?.grantedCapabilities.contains(.fileTransfer) == true

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(deviceName).font(.subheadline.weight(.semibold)).lineLimit(1)

                    if let modeSummary = peer.appliedModeSummary {
                        Text(modeSummary).font(.caption).foregroundStyle(.secondary).fixedSize(
                            horizontal: false, vertical: true)
                    }

                    if let capabilities = peer.activeGrant?.grantedCapabilities {
                        capabilityIconsRow(for: capabilities)
                    }
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 4) {
                    Button("End") {
                        controller.endAuthorizedSession(connectionID: peer.connectionID)
                    }
                    .buttonStyle(.bordered).controlSize(.small).accessibilityLabel(
                        "End session for \(deviceName)")

                    if canSendFiles {
                        Button("Send file...") { pickFilesToSend(to: peer) }
                            .buttonStyle(.bordered).controlSize(.small).accessibilityLabel(
                                "Send file to \(deviceName)")
                    }

                    if peer.session?.isMirroredDisplayDimmed == true {
                        Button("Restore display") { peer.session?.privacyCurtain.restore() }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }

            if let sender = peer.fileSender, !sender.items.isEmpty {
                Divider()
                ForEach(sender.items.suffix(3)) { item in
                    HStack(spacing: 6) {
                        Text(item.name).font(.caption).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(fileTransferStatusText(for: item)).font(.caption2).foregroundStyle(
                            .secondary)
                        if !item.isFinished {
                            Button {
                                sender.cancel(item.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill").font(.caption)
                                    .foregroundStyle(.secondary)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .dropDestination(for: URL.self) { urls, _ in
            guard canSendFiles else { return false }
            controller.sendFiles(urls, to: peer)
            return true
        }
    }

    private func capabilityIconsRow(for capabilities: SessionCapabilities) -> some View {
        HStack(spacing: 8) {
            if capabilities.contains(.videoStreaming) {
                Image(systemName: "display").help("Video").accessibilityLabel("Video active")
            }
            if capabilities.contains(.touchInput) {
                Image(systemName: "hand.tap").help("Touch").accessibilityLabel("Touch active")
            }
            if capabilities.contains(.keyboardInput) {
                Image(systemName: "keyboard").help("Keyboard").accessibilityLabel("Keyboard active")
            }
            if capabilities.contains(.audioStreaming) {
                Image(systemName: "speaker.wave.2").help("Audio").accessibilityLabel("Audio active")
            }
            if capabilities.contains(.gamepad) {
                Image(systemName: "gamecontroller").help("Game controller").accessibilityLabel(
                    "Game controller active")
            }
        }.font(.caption).foregroundStyle(.secondary)
    }

    private func sessionDeviceName(for peer: HostPeer) -> String {
        peer.session?.peer.card.deviceName ?? peer.device.card.deviceName
    }

    private func pendingApprovalTitle(for approval: PendingApproval) -> String {
        let caps = PermissionPromptContent.capabilityNames(for: approval.extra).map {
            $0.localizedLowercase
        }

        if caps.isEmpty {
            return String(
                localized: "\(approval.deviceName) wants to use this Mac",
                comment: "The argument is the device's name.")
        }

        return String(
            localized: "\(approval.deviceName) wants \(caps.joined(separator: ", "))",
            comment:
                "The arguments are the device's name and a list of permissions such as touch or keyboard."
        )
    }

    // MARK: - Properties

    @Bindable var controller: HostController
    @Bindable var settings: HostSettings

    @Environment(\.openWindow) private var openWindow

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            statusHeader

            if !controller.permissionStatus.screenRecording { screenRecordingWarningButton }
            if !controller.activeSessionPeers.isEmpty { activeSessionsSection }
            if controller.menuBarBadge.isVisible { pendingApprovalsSection }
            if settings.showDiagnostics {
                Divider()
                diagnosticsSection
            }

            Divider()

            Button("Pair a new device...") {
                if controller.canStartPairing { controller.startPairing() }
                openWindow(id: "pairing")
                NSApp.activate(ignoringOtherApps: true)
            }.disabled(!controller.canStartPairing && !controller.isPairingActive)

            SettingsLink { Text("Settings...") }.simultaneousGesture(
                TapGesture().onEnded {
                    Task { @MainActor in NSApp.activate(ignoringOtherApps: true) }
                })

            Button("Welcome...") {
                openWindow(id: "welcome")
                NSApp.activate(ignoringOtherApps: true)
            }

            Divider()

            Button("Quit neara") { NSApp.terminate(nil) }
        }.padding(12).frame(width: 300).onAppear {
            settings.refreshLaunchAtLoginStatus()
            controller.permissionStatus.refresh()
        }
    }
}
