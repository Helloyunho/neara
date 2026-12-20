//
//  PendingSessionRequestView.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import SwiftUI

struct PendingSessionRequestView: View {
    // MARK: - Private Properties

    @State private var allowTouch: Bool
    @State private var allowKeyboard: Bool
    @State private var allowAudio: Bool
    @State private var allowUnlock: Bool
    @State private var allowMicrophone: Bool
    @State private var allowGamepad: Bool
    @State private var allowClipboard: Bool
    @State private var allowFileTransfer: Bool

    private var requestedTouch: Bool { extraCapabilities.contains(.touchInput) }

    private var requestedKeyboard: Bool { extraCapabilities.contains(.keyboardInput) }

    private var requestedAudio: Bool { extraCapabilities.contains(.audioStreaming) }

    private var requestedMicrophone: Bool { extraCapabilities.contains(.microphone) }

    private var requestedGamepad: Bool { extraCapabilities.contains(.gamepad) }

    private var requestedUnlock: Bool { extraCapabilities.contains(.macUnlock) }

    private var requestedClipboard: Bool { extraCapabilities.contains(.clipboard) }

    private var requestedFileTransfer: Bool { extraCapabilities.contains(.fileTransfer) }

    private var selectedExtraCapabilities: SessionCapabilities {
        var extra: SessionCapabilities = []

        if requestedTouch && allowTouch { extra.insert(.touchInput) }

        if requestedKeyboard && allowKeyboard { extra.insert(.keyboardInput) }

        if requestedAudio && allowAudio { extra.insert(.audioStreaming) }

        if requestedMicrophone && allowMicrophone { extra.insert(.microphone) }

        if requestedGamepad && allowGamepad { extra.insert(.gamepad) }

        if requestedUnlock && allowUnlock { extra.insert(.macUnlock) }

        if requestedClipboard && allowClipboard { extra.insert(.clipboard) }

        if requestedFileTransfer && allowFileTransfer { extra.insert(.fileTransfer) }

        return extra
    }

    private var selectedCapabilities: SessionCapabilities {
        baseCapabilities.union([.videoStreaming]).union(selectedExtraCapabilities)
    }

    // MARK: - Properties

    let deviceName: String
    let requestID: UUID
    let baseCapabilities: SessionCapabilities
    let extraCapabilities: SessionCapabilities
    let isPermissionChange: Bool
    let onApprove: (SessionCapabilities) -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    isPermissionChange
                        ? "Allow additional permissions?" : "Ready to extend your space?",
                    systemImage: "ipad"
                ).font(.headline).fontDesign(.rounded)

                Text(
                    isPermissionChange
                        ? "\(deviceName) would like additional permissions for this session."
                        : "\(deviceName) would like to start a neara session."
                ).font(.subheadline)
            }

            Divider()

            if !isPermissionChange {
                Label {
                    VStack(alignment: .leading) {
                        Text("Extended display")

                        Text("Share your virtual desktop").font(.caption).foregroundStyle(
                            .secondary)
                    }
                } icon: {
                    Image(systemName: "monitor")
                }
            }

            if requestedTouch {
                Toggle(isOn: $allowTouch) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Touch input")

                            Text("Interact with your desktop").font(.caption).foregroundStyle(
                                .secondary)
                        }
                    } icon: {
                        Image(systemName: "hand.tap")
                    }
                }
            }

            if requestedKeyboard {
                Toggle(isOn: $allowKeyboard) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Keyboard control")

                            Text("Type and use keyboard shortcuts").font(.caption).foregroundStyle(
                                .secondary)
                        }
                    } icon: {
                        Image(systemName: "keyboard")
                    }
                }

                Text("Keyboard access may affect other applications on this Mac.").font(
                    .caption
                ).foregroundStyle(.secondary)
            }

            if requestedAudio {
                Toggle(isOn: $allowAudio) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Audio")

                            Text("Stream system audio from this Mac").font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "speaker.wave.2")
                    }
                }
            }

            if requestedMicrophone {
                Toggle(isOn: $allowMicrophone) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Microphone")

                            Text("Use this device's microphone as an input on this Mac").font(
                                .caption
                            ).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "mic")
                    }
                }

                Text("Also needs the microphone driver installed in neara's Microphone settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if requestedClipboard {
                Toggle(isOn: $allowClipboard) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Clipboard")

                            Text("Share copied text between this Mac and this device").font(
                                .caption
                            ).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "doc.on.clipboard")
                    }
                }
            }

            if requestedFileTransfer {
                Toggle(isOn: $allowFileTransfer) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("File transfer")

                            Text("Receive files from this device into your Downloads folder").font(
                                .caption
                            ).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "arrow.down.doc")
                    }
                }
            }

            if requestedGamepad {
                Toggle(isOn: $allowGamepad) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Game controller")

                            Text("Use controllers connected to this device as gamepads on this Mac")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "gamecontroller")
                    }
                }
            }

            if requestedUnlock {
                Toggle(isOn: $allowUnlock) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Unlock Mac")

                            Text("Unlock this Mac's lock screen after Face ID or Touch ID")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "lock.open")
                    }
                }

                Text("Also needs unlocking turned on in neara's Unlock settings.").font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Button {
                onApprove(selectedCapabilities)
            } label: {
                Text(isPermissionChange ? "Allow" : "Allow this session").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).tint(.accentColor).disabled(
                isPermissionChange && selectedExtraCapabilities.isEmpty)

            Button {
                onDecline()
            } label: {
                Text("Deny").frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
        }.padding().background(.quaternary, in: RoundedRectangle(cornerRadius: 16)).onChange(
            of: requestID
        ) { _, _ in
            allowTouch = isPermissionChange && extraCapabilities.contains(.touchInput)
            allowKeyboard = isPermissionChange && extraCapabilities.contains(.keyboardInput)
            allowAudio = isPermissionChange && extraCapabilities.contains(.audioStreaming)
            allowMicrophone = isPermissionChange && extraCapabilities.contains(.microphone)
            allowGamepad = isPermissionChange && extraCapabilities.contains(.gamepad)
            allowUnlock = isPermissionChange && extraCapabilities.contains(.macUnlock)
            allowClipboard = isPermissionChange && extraCapabilities.contains(.clipboard)
            allowFileTransfer = isPermissionChange && extraCapabilities.contains(.fileTransfer)
        }
    }

    // MARK: - Initialization

    init(
        deviceName: String, requestID: UUID,
        baseCapabilities: SessionCapabilities = [.videoStreaming],
        extraCapabilities: SessionCapabilities, isPermissionChange: Bool = false,
        onApprove: @escaping (SessionCapabilities) -> Void, onDecline: @escaping () -> Void
    ) {
        self.deviceName = deviceName
        self.requestID = requestID
        self.baseCapabilities = baseCapabilities
        self.extraCapabilities = extraCapabilities
        self.isPermissionChange = isPermissionChange
        self.onApprove = onApprove
        self.onDecline = onDecline

        _allowTouch = State(
            initialValue: isPermissionChange && extraCapabilities.contains(.touchInput))
        _allowKeyboard = State(
            initialValue: isPermissionChange && extraCapabilities.contains(.keyboardInput))
        _allowAudio = State(
            initialValue: isPermissionChange && extraCapabilities.contains(.audioStreaming))
        _allowMicrophone = State(
            initialValue: isPermissionChange && extraCapabilities.contains(.microphone))
        _allowGamepad = State(
            initialValue: isPermissionChange && extraCapabilities.contains(.gamepad))
        _allowUnlock = State(
            initialValue: isPermissionChange && extraCapabilities.contains(.macUnlock))
        _allowClipboard = State(
            initialValue: isPermissionChange && extraCapabilities.contains(.clipboard))
        _allowFileTransfer = State(
            initialValue: isPermissionChange && extraCapabilities.contains(.fileTransfer))
    }
}
