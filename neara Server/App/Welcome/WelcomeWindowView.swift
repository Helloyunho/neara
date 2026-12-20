//
//  WelcomeWindowView.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import Combine
import Foundation
import SwiftUI
import UserNotifications

struct WelcomeWindowView: View {
    // MARK: - Private Properties

    private var notificationsAllowed: Bool {
        switch permissionStatus.notifications {
        case .authorized, .provisional: return true
        default: return false
        }
    }

    private var screenRecordingRow: some View {
        permissionRow(
            icon: "video", title: "Screen Recording",
            badge: permissionStatus.screenRecording ? nil : "Required",
            subtitle: "Needed to capture and stream a virtual display to your device."
        ) {
            if permissionStatus.screenRecording {
                statusBadge(
                    title: "On", systemImage: "checkmark.circle.fill", color: Color.green)
            } else {
                Button("Turn On") { permissionStatus.requestScreenRecording() }.buttonStyle(
                    .borderedProminent
                ).controlSize(.small).accessibilityLabel("Turn on Screen Recording")
            }
        }
    }

    private var accessibilityRow: some View {
        permissionRow(
            icon: "accessibility", title: "Accessibility",
            badge: permissionStatus.accessibility ? nil : "Required",
            subtitle: "Needed for Apple Pencil, trackpad, and touch or keyboard input."
        ) {
            if permissionStatus.accessibility {
                statusBadge(
                    title: "On", systemImage: "checkmark.circle.fill", color: Color.green)
            } else {
                Button("Turn On") { permissionStatus.requestAccessibility() }.buttonStyle(
                    .borderedProminent
                ).controlSize(.small).accessibilityLabel("Turn on Accessibility")
            }
        }
    }

    private var notificationsRow: some View {
        permissionRow(
            icon: "bell.badge", title: "Notifications", badge: nil,
            subtitle: "Lets you Allow or Deny device requests right from a banner."
        ) {
            if notificationsAllowed {
                statusBadge(
                    title: "Allowed", systemImage: "checkmark.circle.fill", color: Color.green)
            } else if permissionStatus.notifications == .denied {
                Button("Open Settings") { permissionStatus.requestNotifications() }.buttonStyle(
                    .bordered
                ).controlSize(.small).accessibilityLabel("Open Notification settings")
            } else {
                Button("Allow") { permissionStatus.requestNotifications() }.buttonStyle(.bordered)
                    .controlSize(.small).accessibilityLabel("Allow Notifications")
            }
        }
    }

    private var localNetworkRow: some View {
        permissionRow(
            icon: "wifi", title: "Local Network", badge: nil,
            subtitle: "Lets your device find this Mac nearby. macOS will ask on first use."
        ) { Text("On first use").font(.caption).foregroundStyle(.secondary) }
    }

    private var launchAtLoginRow: some View {
        permissionRow(
            icon: "arrow.clockwise.circle", title: "Launch at login", badge: nil,
            subtitle: "Start neara in the menu bar whenever you sign in."
        ) {
            Toggle("Launch at login", isOn: $settings.launchAtLogin).labelsHidden().toggleStyle(
                .switch
            ).accessibilityLabel("Launch at login")
        }
    }

    // MARK: - Private Methods

    private func permissionRow<Trailing: View>(
        icon: String, title: LocalizedStringKey, badge: LocalizedStringKey?,
        subtitle: LocalizedStringKey,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(
                Color.accentColor
            ).frame(width: 28).accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.headline).fontDesign(.rounded)

                    if let badge {
                        Text(badge).font(.caption2.weight(.semibold)).foregroundStyle(
                            Color.red
                        ).padding(.horizontal, 6).padding(.vertical, 2).background(
                            Color.red.opacity(0.14), in: Capsule())
                    }
                }

                Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(
                    horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            trailing()
        }.padding(12).background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        ).overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(
                Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func statusBadge(title: LocalizedStringKey, systemImage: String, color: Color)
        -> some View
    {
        Label(title, systemImage: systemImage).font(.caption.weight(.semibold)).foregroundStyle(
            color
        ).labelStyle(.titleAndIcon)
    }

    // MARK: - Properties

    var permissionStatus: MacPermissionStatus
    @Bindable var settings: HostSettings

    @AppStorage("neara.onboarding.v1.done") private var onboardingDone = false

    @Environment(\.dismiss) private var dismiss

    // MARK: - Body

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                //                NearlingView(mood: .happy, size: 96)

                Text("Welcome to neara").font(.title2.weight(.bold)).fontDesign(.rounded)

                Text("Far away, right beside you.").font(.subheadline.weight(.medium)).fontDesign(
                    .rounded
                ).foregroundStyle(Color.accentColor)
            }.padding(.top, 4)

            VStack(spacing: 10) {
                screenRecordingRow
                accessibilityRow
                notificationsRow
                localNetworkRow
                launchAtLoginRow
            }

            VStack(spacing: 10) {
                if !permissionStatus.screenRecording {
                    Text(
                        "Screen Recording is required to stream a virtual display. You can also turn it on later in System Settings."
                    ).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    onboardingDone = true
                    dismiss()
                } label: {
                    Text("Done").font(.headline).fontDesign(.rounded).frame(minWidth: 140)
                }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        }.padding(24).frame(width: 460).onAppear {
            permissionStatus.refresh()
            settings.refreshLaunchAtLoginStatus()
        }.onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            permissionStatus.refresh()
            settings.refreshLaunchAtLoginStatus()
        }
    }
}
