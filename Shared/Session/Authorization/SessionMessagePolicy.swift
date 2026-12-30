//
//  SessionMessagePolicy.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

nonisolated struct SessionMessagePolicy {

    let senderRole: DeviceRole
    let requiredCapability: SessionCapabilities
    let minimumPayloadSize: Int
    let maximumPayloadSize: Int

    init(
        senderRole: DeviceRole, requiredCapability: SessionCapabilities,
        minimumPayloadSize: Int = 1, maximumPayloadSize: Int
    ) {
        self.senderRole = senderRole
        self.requiredCapability = requiredCapability
        self.minimumPayloadSize = minimumPayloadSize
        self.maximumPayloadSize = maximumPayloadSize
    }
}

nonisolated extension SessionMessagePolicy {
    static func policy(for type: MessageType) -> Self? {
        switch type {
        case .videoConfiguration:
            return Self(
                senderRole: .host, requiredCapability: .videoStreaming,
                maximumPayloadSize: 128 * 1024)

        case .videoFrame:
            return Self(
                senderRole: .host, requiredCapability: .videoStreaming,
                maximumPayloadSize: 16 * 1024 * 1024 - SessionPayload.headerSize)

        case .touchInput:
            return Self(
                senderRole: .client, requiredCapability: .touchInput,
                maximumPayloadSize: TouchInput.maximumPayloadSize)

        case .stylusInput:
            return Self(
                senderRole: .client, requiredCapability: .touchInput,
                minimumPayloadSize: StylusInput.payloadSize,
                maximumPayloadSize: StylusInput.payloadSize)

        case .mouseInput:
            return Self(
                senderRole: .client, requiredCapability: .touchInput,
                minimumPayloadSize: MouseInput.payloadSize,
                maximumPayloadSize: MouseInput.payloadSize)

        case .gamepadInput:
            return Self(
                senderRole: .client, requiredCapability: .gamepad,
                minimumPayloadSize: GamepadInput.payloadSize,
                maximumPayloadSize: GamepadInput.payloadSize)

        case .gamepadRumble:
            return Self(
                senderRole: .host, requiredCapability: .gamepad,
                minimumPayloadSize: GamepadRumble.payloadSize,
                maximumPayloadSize: GamepadRumble.payloadSize)

        case .requestKeyframe:
            return Self(
                senderRole: .client, requiredCapability: .videoStreaming, minimumPayloadSize: 0,
                maximumPayloadSize: 0)

        case .keyboardInput:
            return Self(
                senderRole: .client, requiredCapability: .keyboardInput,
                minimumPayloadSize: KeyboardInput.minimumPayloadSize,
                maximumPayloadSize: KeyboardInput.maximumPayloadSize)

        case .audioConfiguration:
            return Self(
                senderRole: .host, requiredCapability: .audioStreaming, maximumPayloadSize: 256)

        case .audioFrame:
            return Self(
                senderRole: .host, requiredCapability: .audioStreaming, maximumPayloadSize: 8 * 1024
            )

        case .latencyProbe:
            return Self(
                senderRole: .client, requiredCapability: .videoStreaming,
                minimumPayloadSize: LatencyProbe.payloadSize,
                maximumPayloadSize: LatencyProbe.payloadSize)

        case .videoFeedback:
            return Self(
                senderRole: .client, requiredCapability: .videoStreaming,
                minimumPayloadSize: VideoFeedback.payloadSize,
                maximumPayloadSize: VideoFeedback.payloadSize)

        case .latencyProbeReply:
            return Self(
                senderRole: .host, requiredCapability: .videoStreaming,
                minimumPayloadSize: LatencyProbeReply.payloadSize,
                maximumPayloadSize: LatencyProbeReply.payloadSize)

        case .permissionChangeRequest:
            return Self(
                senderRole: .client, requiredCapability: .videoStreaming,
                maximumPayloadSize: PermissionChangeRequest.maximumPayloadSize)

        case .permissionChangeResult:
            return Self(
                senderRole: .host, requiredCapability: .videoStreaming,
                maximumPayloadSize: PermissionChangeResult.maximumPayloadSize)

        case .displayConfigurationRequest:
            return Self(
                senderRole: .client, requiredCapability: .videoStreaming,
                maximumPayloadSize: DisplayConfigurationRequest.maximumPayloadSize)

        case .displayConfigurationApplied:
            return Self(
                senderRole: .host, requiredCapability: .videoStreaming,
                maximumPayloadSize: DisplayConfigurationApplied.maximumPayloadSize)

        case .macUnlockStatus:
            return Self(
                senderRole: .host, requiredCapability: .macUnlock,
                maximumPayloadSize: MacUnlockStatus.maximumPayloadSize)

        case .macUnlockChallengeRequest:
            return Self(
                senderRole: .client, requiredCapability: .macUnlock,
                maximumPayloadSize: MacUnlockChallengeRequest.maximumPayloadSize)

        case .macUnlockChallenge:
            return Self(
                senderRole: .host, requiredCapability: .macUnlock,
                maximumPayloadSize: MacUnlockChallenge.maximumPayloadSize)

        case .macUnlockProof:
            return Self(
                senderRole: .client, requiredCapability: .macUnlock,
                maximumPayloadSize: MacUnlockProof.maximumPayloadSize)

        case .macUnlockResult:
            return Self(
                senderRole: .host, requiredCapability: .macUnlock,
                maximumPayloadSize: MacUnlockResult.maximumPayloadSize)

        case .microphoneConfiguration:
            return Self(
                senderRole: .client, requiredCapability: .microphone, maximumPayloadSize: 256)

        case .microphoneFrame:
            return Self(
                senderRole: .client, requiredCapability: .microphone, maximumPayloadSize: 4 * 1024)

        case .clientClipboard:
            return Self(
                senderRole: .client, requiredCapability: .clipboard,
                maximumPayloadSize: ClipboardText.maximumByteCount)

        case .hostClipboard:
            return Self(
                senderRole: .host, requiredCapability: .clipboard,
                maximumPayloadSize: ClipboardText.maximumByteCount)

        case .fileOffer:
            return Self(
                senderRole: .client, requiredCapability: .fileTransfer,
                maximumPayloadSize: FileOffer.maximumPayloadSize)

        case .fileStatus:
            return Self(
                senderRole: .host, requiredCapability: .fileTransfer,
                maximumPayloadSize: FileStatus.maximumPayloadSize)

        case .fileChunk:
            return Self(
                senderRole: .client, requiredCapability: .fileTransfer,
                minimumPayloadSize: FileChunk.headerSize + 1,
                maximumPayloadSize: FileChunk.maximumPayloadSize)

        case .fileCancel:
            return Self(
                senderRole: .client, requiredCapability: .fileTransfer,
                maximumPayloadSize: FileCancel.maximumPayloadSize)

        case .videoPause:
            return Self(
                senderRole: .client, requiredCapability: .videoStreaming, minimumPayloadSize: 1,
                maximumPayloadSize: 1)

        case .hostFileOffer:
            return Self(
                senderRole: .host, requiredCapability: .fileTransfer,
                maximumPayloadSize: FileOffer.maximumPayloadSize)

        case .clientFileStatus:
            return Self(
                senderRole: .client, requiredCapability: .fileTransfer,
                maximumPayloadSize: FileStatus.maximumPayloadSize)

        case .hostFileChunk:
            return Self(
                senderRole: .host, requiredCapability: .fileTransfer,
                minimumPayloadSize: FileChunk.headerSize + 1,
                maximumPayloadSize: FileChunk.maximumPayloadSize)

        case .hostFileCancel:
            return Self(
                senderRole: .host, requiredCapability: .fileTransfer,
                maximumPayloadSize: FileCancel.maximumPayloadSize)

        default: return nil
        }
    }
}
