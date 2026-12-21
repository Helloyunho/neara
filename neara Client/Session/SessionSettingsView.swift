//
//  SessionSettingsView.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SwiftUI

struct SessionSettingsView: View {
    // MARK: - Private Properties

    private static let orderedScales: [DisplayScale] = [
        .retina1_5x, .retina1x, .standard1_5x, .standard1x, .half, .moreSpace,
    ]

    private static let orderedFrameRates: [FrameRatePreference] = [.fps30, .fps60, .fps120]

    private var bitratePickerTags: [Int] {
        var tags = [0] + BitratePreference.fixedChoices

        if case .fixed(let megabitsPerSecond) = controller.currentPeerPreferences.bitrate,
            !tags.contains(megabitsPerSecond)
        {
            tags.append(megabitsPerSecond)
        }

        return tags
    }

    private var permissionStatusFriendly: FriendlyStatus? {
        guard let message = controller.sessionStatusMessage, !message.isEmpty else { return nil }

        if message == String(localized: "Your Mac declined the permission request.")
            || message == String(localized: "Your permission request timed out.")
        {
            return FriendlyStatus.make(.permissionDeniedMidSession, raw: message)
        }

        return FriendlyStatus.make(.other(raw: message), raw: message)
    }

    private var displaySection: some View {
        Section {
            Picker("Resolution", selection: displayScaleBinding) {
                ForEach(Self.orderedScales, id: \.self) { scale in
                    Text(resolutionPickerLabel(scale)).tag(scale)
                }
            }

            Picker("Screen", selection: displaySourceBinding) {
                Text("Extended display").tag(DisplaySource.extended)
                Text("Mirror Mac screen").tag(DisplaySource.mirror)
            }

            if let displays = controller.appliedDisplayConfiguration?.mirrorDisplays,
                displays.count > 1, controller.currentPeerPreferences.displaySource == .mirror
            {
                Picker("Mac display", selection: mirrorDisplayBinding) {
                    ForEach(displays) { display in Text(display.name).tag(display.id) }
                }
            }

            if controller.currentPeerPreferences.displaySource == .mirror {
                Toggle("Dim Mac display", isOn: dimMirroredDisplayBinding)

                if controller.currentPeerPreferences.dimMirroredDisplay,
                    controller.appliedDisplayConfiguration?.isMirroredDisplayDimmed == false
                {
                    Label(
                        "Your Mac's display isn't dimmed.",
                        systemImage: "exclamationmark.triangle"
                    ).font(.footnote).foregroundStyle(.orange)
                }
            }

            Picker("Frame rate", selection: frameRateBinding) {
                ForEach(Self.orderedFrameRates, id: \.self) { rate in
                    Text("\(rate.rawValue) fps").tag(rate)
                }
            }

            if controller.deviceSupportsHDR {
                Toggle("HDR", isOn: hdrBinding)
            }
        } header: {
            Text("Display")
        } footer: {
            if let applied = controller.appliedDisplayConfiguration {
                Text(appliedConfigurationSummary(applied))
            } else {
                Text("Waiting for your Mac's display configuration...")
            }
        }
    }

    private var streamingSection: some View {
        Section {
            Picker("Bitrate", selection: bitrateBinding) {
                ForEach(bitratePickerTags, id: \.self) { tag in
                    Text(tag == 0 ? "Auto" : "\(tag) Mbps").tag(tag)
                }
            }
        } header: {
            Text("Streaming")
        } footer: {
            if let applied = controller.appliedDisplayConfiguration {
                Text("Your Mac caps streaming at \(formatBitRate(applied.maximumBitRate)).")
            }
        }
    }

    private var permissionsSection: some View {
        Section {
            Toggle("Touch", isOn: capabilityBinding(for: .touchInput))

            Toggle("Keyboard", isOn: capabilityBinding(for: .keyboardInput))

            Toggle(
                "Audio", isOn: capabilityBinding(for: .audioStreaming, syncAudioPreference: true))

            Toggle("Game controller", isOn: capabilityBinding(for: .gamepad))

            Toggle("Clipboard", isOn: capabilityBinding(for: .clipboard))

            Toggle("File transfer", isOn: capabilityBinding(for: .fileTransfer))

            Toggle("Microphone", isOn: capabilityBinding(for: .microphone))

            if let failure = controller.microphoneFailure {
                Text(microphoneFailureMessage(failure)).font(.caption).foregroundStyle(.secondary)
            }

            Toggle("Unlock Mac", isOn: capabilityBinding(for: .macUnlock))

            if !controller.pendingPermissionChangeRequestIDs.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)

                    Text("Waiting for your Mac...").font(.callout).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Permissions")
        } footer: {
            if let status = permissionStatusFriendly {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(status.title). \(status.message)").foregroundStyle(Color.red)

                    if showDiagnostics, let raw = status.rawDetail, !raw.isEmpty {
                        Text(raw).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(
                    "Turning a permission off applies immediately. Raising above what your Mac saved asks for approval."
                )
            }
        }
    }

    private var gameControllersSection: some View {
        Section {
            if controller.gameControllers.entries.isEmpty {
                Text("No controller connected").foregroundStyle(.secondary)
            }

            ForEach(controller.gameControllers.entries) { entry in
                LabeledContent {
                    if let slot = entry.slot {
                        Text("Player \(slot + 1)")
                    } else {
                        Text("Not used").foregroundStyle(.secondary)
                    }
                } label: {
                    Label(entry.name, systemImage: "gamecontroller")
                }
            }
        } header: {
            Text("Game Controllers")
        } footer: {
            Text(
                "Connect a controller to this device over Bluetooth or a cable. It acts as a gamepad on your Mac while Game controller is on. Up to \(GamepadInput.maximumSlots) controllers are used."
            )
        }
    }

    private var viewSection: some View {
        Section {
            Picker("Modifier bar", selection: $modifierBarMode) {
                ForEach(ModifierBarMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }

            Toggle("Show touches as cursor", isOn: showTouchCursorBinding)

            Toggle("Show stats", isOn: $showStatsOverlay)
        } header: {
            Text("View")
        } footer: {
            Text(
                modifierBarMode == .fixed
                    ? "Always shown below the Mac screen."
                    : "Floats over the Mac screen and can be toggled from the toolbar.")
        }
    }

    private var displayScaleBinding: Binding<DisplayScale> {
        Binding(
            get: { controller.currentPeerPreferences.displayScale },
            set: { newValue in
                controller.updateCurrentPeerPreferences { prefs in prefs.displayScale = newValue }
            })
    }

    private var displaySourceBinding: Binding<DisplaySource> {
        Binding(
            get: { controller.currentPeerPreferences.displaySource },
            set: { newValue in
                controller.updateCurrentPeerPreferences { prefs in prefs.displaySource = newValue }
            })
    }

    private var mirrorDisplayBinding: Binding<UInt32> {
        Binding(
            get: {
                controller.appliedDisplayConfiguration?.mirroredDisplayID
                    ?? controller.currentPeerPreferences.mirrorDisplayID ?? 0
            },
            set: { newValue in
                controller.updateCurrentPeerPreferences { prefs in prefs.mirrorDisplayID = newValue
                }
            })
    }

    private var frameRateBinding: Binding<FrameRatePreference> {
        Binding(
            get: { controller.currentPeerPreferences.frameRate },
            set: { newValue in
                controller.updateCurrentPeerPreferences { prefs in prefs.frameRate = newValue }
            })
    }

    private var hdrBinding: Binding<Bool> {
        Binding(
            get: { controller.currentPeerPreferences.hdrEnabled },
            set: { newValue in
                controller.updateCurrentPeerPreferences { prefs in prefs.hdrEnabled = newValue }
            })
    }

    private var dimMirroredDisplayBinding: Binding<Bool> {
        Binding(
            get: { controller.currentPeerPreferences.dimMirroredDisplay },
            set: { newValue in
                controller.updateCurrentPeerPreferences { prefs in
                    prefs.dimMirroredDisplay = newValue
                }
            })
    }

    private var bitrateBinding: Binding<Int> {
        Binding(
            get: {
                switch controller.currentPeerPreferences.bitrate {
                case .auto: return 0
                case .fixed(let megabitsPerSecond): return megabitsPerSecond
                }
            },
            set: { newTag in
                let preference: BitratePreference =
                    newTag == 0 ? .auto : .fixed(megabitsPerSecond: newTag)

                controller.updateCurrentPeerPreferences { prefs in prefs.bitrate = preference }
            })
    }

    private var showTouchCursorBinding: Binding<Bool> {
        Binding(
            get: { controller.currentPeerPreferences.showTouchCursor },
            set: { newValue in
                controller.updateCurrentPeerPreferences { prefs in prefs.showTouchCursor = newValue
                }
            })
    }

    // MARK: - Private Methods

    private func microphoneFailureMessage(_ failure: MicrophoneError) -> String {
        switch failure {
        case .permissionDenied:
            return String(
                localized: "Allow microphone access for neara in Settings.",
                comment: "Shown under the Microphone toggle when iOS denied access.")
        case .unsupportedInputFormat, .engineFailed:
            return String(
                localized: "The microphone could not be started.",
                comment: "Shown under the Microphone toggle when capture failed.")
        }
    }

    private func capabilityBinding(
        for capability: SessionCapabilities, syncAudioPreference: Bool = false
    ) -> Binding<Bool> {
        Binding(
            get: { controller.activeCapabilities.contains(capability) },
            set: { enabled in
                var next = controller.activeCapabilities
                next.insert(.videoStreaming)

                if enabled { next.insert(capability) } else { next.remove(capability) }

                if syncAudioPreference {
                    controller.updateCurrentPeerPreferences { prefs in
                        prefs.audioEnabled = enabled
                    }
                }

                controller.requestPermissionChange(next)
            })
    }

    private func resolutionPickerLabel(_ scale: DisplayScale) -> String {
        switch scale {
        case .retina1x:
            return String(localized: "Sharp (2x)", comment: "Display resolution option.")
        case .standard1x:
            return String(localized: "Standard (1x)", comment: "Display resolution option.")
        case .half: return String(localized: "Fast (0.5x)", comment: "Display resolution option.")
        case .moreSpace:
            return String(localized: "More space (2x)", comment: "Display resolution option.")
        case .retina1_5x:
            return String(localized: "Sharp more space (3x)", comment: "Display resolution option.")
        case .standard1_5x:
            return String(
                localized: "Standard more space (1.5x)", comment: "Display resolution option.")
        }
    }

    private func scaleLabel(_ scale: DisplayScale) -> String {
        switch scale {
        case .retina1x: return "2x"
        case .standard1x: return "1x"
        case .half: return "0.5x"
        case .moreSpace:
            return String(localized: "More space", comment: "Short display scale label.")
        case .retina1_5x: return "3x"
        case .standard1_5x: return "1.5x"
        }
    }

    private func appliedConfigurationSummary(_ applied: DisplayConfigurationApplied) -> String {
        let mode = applied.mode
        let hiDPI = mode.hiDPI ? " HiDPI" : ""
        let ceiling = formatBitRate(applied.maximumBitRate)
        let codec = applied.codec.map { " | \($0.displayName)" } ?? ""

        return String(
            localized:
                "Mac is using \(mode.pixelWidth)x\(mode.pixelHeight) | \(applied.frameRate.rawValue) fps\(codec) (\(scaleLabel(mode.scale))\(hiDPI), max \(ceiling))",
            comment:
                "Applied display mode. Arguments: pixel width, pixel height, frame rate, optional codec suffix, scale, optional HiDPI suffix, bitrate ceiling."
        )
    }

    private func formatBitRate(_ bitsPerSecond: Int) -> String {
        if bitsPerSecond % 1_000_000 == 0 {
            return String(
                localized: "\(bitsPerSecond / 1_000_000) Mbps",
                comment: "Bitrate in megabits per second.")
        }

        let mbps = (Double(bitsPerSecond) / 1_000_000.0).formatted(
            .number.precision(.fractionLength(1)))
        return String(localized: "\(mbps) Mbps", comment: "Bitrate in megabits per second.")
    }

    // MARK: - Properties

    @Bindable var controller: ClientController
    @Binding var showStatsOverlay: Bool
    @Binding var modifierBarMode: ModifierBarMode

    @Environment(\.dismiss) private var dismiss

    @AppStorage("neara.showDiagnostics") private var showDiagnostics = false

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Form {
                displaySection
                streamingSection
                permissionsSection
                gameControllersSection
                viewSection
            }.navigationTitle("Session Settings").navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }.tint(.brand)
    }
}
