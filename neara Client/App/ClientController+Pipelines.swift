//
//  ClientController+Pipelines.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import os

extension ClientController {
    func requestPermissionChange(_ caps: SessionCapabilities) {
        guard trustOperationsAvailable, trustedConnectionState == .connected,
            case .authorized(let connectionID, let grant) = clientSessionState,
            activeAuthenticatedConnectionID == connectionID
        else { return }

        do {
            try caps.validate()

            let currentActive = grant.grantedCapabilities
            if currentActive.contains(.audioStreaming) && !caps.contains(.audioStreaming) {
                closeAudioPipeline()
            }
            if currentActive.contains(.touchInput) && !caps.contains(.touchInput) {
                stopTouchSender()
            }
            if currentActive.contains(.keyboardInput) && !caps.contains(.keyboardInput) {
                stopKeyboardSender()
            }
            if currentActive.contains(.microphone) && !caps.contains(.microphone) {
                stopMicrophoneSender()
            }
            if currentActive.contains(.gamepad) && !caps.contains(.gamepad) {
                stopGamepadSender()
            }
            if currentActive.contains(.clipboard) && !caps.contains(.clipboard) {
                stopClipboardSync()
            }
            if currentActive.contains(.fileTransfer) && !caps.contains(.fileTransfer) {
                stopFileSender()
            }

            let request = PermissionChangeRequest(requestID: UUID(), requested: caps)
            try request.validate()
            let payload = try request.serialize()
            let message = StreamMessage.control(.permissionChangeRequest, payload: payload)

            pendingPermissionChangeRequestIDs.insert(request.requestID)

            try sendSessionMessage(message, connectionID: connectionID, sessionID: grant.sessionID)

            NearaLog.session.info("Permission change requested: \(caps.rawValue, privacy: .public)")

        } catch {
            NearaLog.session.error(
                "Permission change request failed: \(String(describing: error), privacy: .public)")
        }
    }

    func acceptPermissionChangeResult(_ payload: Data) throws {
        guard case .authorized(let connectionID, _) = clientSessionState,
            activeAuthenticatedConnectionID == connectionID
        else { throw SessionAuthorizationError.invalidState }

        let result = try PermissionChangeResult.deserialize(payload)

        pendingPermissionChangeRequestIDs.remove(result.requestID)

        try clientSessionState.updateActiveCapabilities(result.active, on: connectionID)

        activeCapabilities = result.active
        reconcileMacUnlock(for: result.active)
        peerSavedGrant = result.savedGrant
        persistPeerSavedGrant(result.savedGrant)

        if case .authorized(_, let updatedGrant) = clientSessionState {
            try reconcileClientPipelines(for: updatedGrant)
        }

        switch result.outcome {
        case .applied, .approved: sessionStatusMessage = nil

        case .denied:
            sessionStatusMessage = String(localized: "Your Mac declined the permission request.")

        case .timedOut:
            sessionStatusMessage = String(localized: "Your permission request timed out.")
        }

        NearaLog.session.info(
            "Permission change result: \(result.outcome.rawValue, privacy: .public) active=\(result.active.rawValue, privacy: .public) savedGrant=\(result.savedGrant.rawValue, privacy: .public)"
        )
    }

    func reconcileClientPipelines(for grant: SessionGrant) throws {
        guard let context = sessionResources.context, context.sessionID == grant.sessionID,
            let scope = connection.makeSessionWorkScope(context), sessionResources.accepts(scope)
        else { return }

        let caps = grant.grantedCapabilities

        if caps.contains(.audioStreaming) {
            if sessionAudioPipeline == nil { try startAudioPipeline(scope: scope) }
        } else {
            closeAudioPipeline()
        }

        if caps.contains(.touchInput) {
            if sessionTouchSender == nil { try startTouchSender(scope: scope, grant: grant) }
        } else {
            stopTouchSender(sendRelease: false)
        }

        if caps.contains(.keyboardInput) {
            if sessionKeyboardSender == nil { try startKeyboardSender(scope: scope, grant: grant) }
        } else {
            stopKeyboardSender(sendRelease: false)
        }

        if caps.contains(.microphone) {
            if sessionMicrophoneSender == nil {
                try startMicrophoneSender(scope: scope, grant: grant)
            }
        } else {
            stopMicrophoneSender()
        }

        if caps.contains(.gamepad) {
            if sessionGamepadSender == nil { try startGamepadSender(scope: scope, grant: grant) }
        } else {
            stopGamepadSender(sendRelease: false)
        }

        if caps.contains(.clipboard) {
            if sessionClipboard == nil { try startClipboardSync(scope: scope, grant: grant) }
        } else {
            stopClipboardSync()
        }

        if caps.contains(.fileTransfer) {
            if sessionFileSender == nil { try startFileSender(scope: scope) }
            if sessionFileReceiver == nil { try startFileReceiver(scope: scope) }
        } else {
            stopFileSender()
            stopFileReceiver()
        }
    }

    func startAudioPipeline(scope: SessionWorkScope) throws {
        let context = scope.context
        let audioPipeline = SessionAudioPipeline(scope: scope)

        let adopted = sessionResources.adopt(audioPipeline, scope: scope) { [weak self] pipeline in
            if self?.sessionAudioPipeline === pipeline { self?.sessionAudioPipeline = nil }

            pipeline.close()
        }

        guard adopted else { throw SessionWorkError.inactiveSession }

        try scope.checkActive()

        sessionAudioPipeline = audioPipeline

        NearaLog.session.info(
            "Audio session pipeline acquired: \(context.sessionID.uuidString, privacy: .public)")
    }

    func startTouchSender(scope: SessionWorkScope, grant: SessionGrant) throws {
        let context = scope.context
        let sender = SessionTouchSender(scope: scope, connection: connection, grant: grant) {
            [weak self] reason in
            Task { @MainActor [weak self] in
                guard let self, self.sessionResources.context == context else { return }

                self.abortTrustedConnection(reason: reason)
            }
        }

        let adopted = sessionResources.adopt(sender, scope: scope) { [weak self] sender in
            sender.close()

            if self?.sessionTouchSender === sender { self?.sessionTouchSender = nil }
        }

        guard adopted else { throw SessionWorkError.inactiveSession }

        try scope.checkActive()

        sessionTouchSender = sender

        NearaLog.session.info(
            "Touch client sender acquired: \(context.sessionID.uuidString, privacy: .public)")
    }

    func startKeyboardSender(scope: SessionWorkScope, grant: SessionGrant) throws {
        let context = scope.context
        let sender = SessionKeyboardSender(scope: scope, connection: connection, grant: grant) {
            [weak self] reason in
            Task { @MainActor [weak self] in
                guard let self, self.sessionResources.context == context else { return }

                self.abortTrustedConnection(reason: reason)
            }
        }

        let adopted = sessionResources.adopt(sender, scope: scope) { [weak self] sender in
            sender.close()

            if self?.sessionKeyboardSender === sender { self?.sessionKeyboardSender = nil }
        }

        guard adopted else { throw SessionWorkError.inactiveSession }

        try scope.checkActive()

        sessionKeyboardSender = sender

        NearaLog.session.info(
            "Keyboard client sender acquired: \(context.sessionID.uuidString, privacy: .public)")
    }

    func startGamepadSender(scope: SessionWorkScope, grant: SessionGrant) throws {
        let context = scope.context
        let sender = SessionGamepadSender(
            scope: scope, connection: connection, grant: grant, monitor: gameControllers
        ) { [weak self] reason in
            Task { @MainActor [weak self] in
                guard let self, self.sessionResources.context == context else { return }

                self.abortTrustedConnection(reason: reason)
            }
        }

        let adopted = sessionResources.adopt(sender, scope: scope) { [weak self] sender in
            sender.close()
            self?.gameControllers.stopAllRumble()

            if self?.sessionGamepadSender === sender { self?.sessionGamepadSender = nil }
        }

        guard adopted else { throw SessionWorkError.inactiveSession }

        try scope.checkActive()

        sessionGamepadSender = sender

        NearaLog.session.info(
            "Gamepad client sender acquired: \(context.sessionID.uuidString, privacy: .public)")
    }

    func startMicrophoneSender(scope: SessionWorkScope, grant: SessionGrant) throws {
        let context = scope.context
        let sender = SessionMicrophoneSender(scope: scope, connection: connection, grant: grant) {
            [weak self] error in
            Task { @MainActor [weak self] in
                guard let self, self.sessionResources.context == context else { return }

                self.handleMicrophoneFailure(error, grant: grant)
            }
        }

        let adopted = sessionResources.adopt(sender, scope: scope) { [weak self] sender in
            sender.close()

            if self?.sessionMicrophoneSender === sender { self?.sessionMicrophoneSender = nil }
        }

        guard adopted else { throw SessionWorkError.inactiveSession }

        try scope.checkActive()

        sessionMicrophoneSender = sender
        sender.start()

        NearaLog.session.info(
            "Microphone client sender acquired: \(context.sessionID.uuidString, privacy: .public)")
    }

    func stopMicrophoneSender() {
        guard let sender = sessionMicrophoneSender else { return }

        sessionMicrophoneSender = nil
        sender.close()

        NearaLog.session.info("Microphone client sender stopped")
    }

    /// A microphone that cannot run (access denied, no input, engine error)
    /// must not end the session: the permission is handed back instead.
    private func handleMicrophoneFailure(_ error: MicrophoneError, grant: SessionGrant) {
        NearaLog.session.error(
            "Microphone unavailable: \(String(describing: error), privacy: .public)")

        sessionMicrophoneSender = nil

        guard case .authorized(_, let current) = clientSessionState,
            current.sessionID == grant.sessionID
        else { return }

        microphoneFailure = error
        requestPermissionChange(current.grantedCapabilities.subtracting(.microphone))
    }

    func stopTouchSender(sendRelease: Bool = true) {
        guard let sender = sessionTouchSender else { return }

        if sendRelease && sender.isActive { sender.send([]) }

        sessionTouchSender = nil
        sender.close()

        NearaLog.session.info("Touch client sender stopped")
    }

    func startClipboardSync(scope: SessionWorkScope, grant: SessionGrant) throws {
        let context = scope.context
        let clipboard = ClientClipboard { [weak self] text in
            guard let self, self.sessionResources.context == context,
                let payload = ClipboardText.payload(for: text)
            else { return }

            try? self.sendSessionMessage(
                .control(.clientClipboard, payload: payload), connectionID: context.connectionID,
                sessionID: context.sessionID)
        }

        let adopted = sessionResources.adopt(clipboard, scope: scope) { [weak self] clipboard in
            clipboard.close()

            if self?.sessionClipboard === clipboard { self?.sessionClipboard = nil }
        }

        guard adopted else { throw SessionWorkError.inactiveSession }

        try scope.checkActive()

        sessionClipboard = clipboard

        NearaLog.session.info(
            "Clipboard sync started: \(context.sessionID.uuidString, privacy: .public)")
    }

    func startFileSender(scope: SessionWorkScope) throws {
        let context = scope.context
        let sender = ClientFileSender { [weak self] type, payload in
            guard let self, self.sessionResources.context == context else { return false }

            do {
                try self.sendSessionMessage(
                    .control(type, payload: payload), connectionID: context.connectionID,
                    sessionID: context.sessionID)
                return true
            } catch { return false }
        }

        let adopted = sessionResources.adopt(sender, scope: scope) { [weak self] sender in
            sender.close()

            if self?.sessionFileSender === sender { self?.sessionFileSender = nil }
        }

        guard adopted else { throw SessionWorkError.inactiveSession }

        try scope.checkActive()

        sessionFileSender = sender

        NearaLog.session.info(
            "File sender started: \(context.sessionID.uuidString, privacy: .public)")
    }

    func stopFileSender() {
        sessionFileSender?.close()
        sessionFileSender = nil
    }

    func startFileReceiver(scope: SessionWorkScope) throws {
        let context = scope.context
        let receiver = ClientFileReceiver { [weak self] status in
            self?.sendFileStatus(status, context: context)
        }

        let adopted = sessionResources.adopt(receiver, scope: scope) { [weak self] receiver in
            receiver.close()

            if self?.sessionFileReceiver === receiver { self?.sessionFileReceiver = nil }
        }

        guard adopted else { throw SessionWorkError.inactiveSession }

        try scope.checkActive()

        sessionFileReceiver = receiver

        NearaLog.session.info(
            "File receiver started: \(context.sessionID.uuidString, privacy: .public)")
    }

    private func sendFileStatus(_ status: FileStatus, context: SessionContext) {
        do {
            try sendSessionMessage(
                .control(.clientFileStatus, payload: try status.serialize()),
                connectionID: context.connectionID, sessionID: context.sessionID)
        } catch {
            NearaLog.session.error(
                "File status not sent: \(String(describing: error), privacy: .public)")
        }
    }

    func stopFileReceiver() {
        sessionFileReceiver?.close()
        sessionFileReceiver = nil
    }

    func stopClipboardSync() {
        sessionClipboard?.close()
        sessionClipboard = nil
    }

    func stopGamepadSender(sendRelease: Bool = true) {
        guard let sender = sessionGamepadSender else { return }

        if sendRelease && sender.isActive { sender.disconnectAll() }

        sessionGamepadSender = nil
        sender.close()
        gameControllers.stopAllRumble()

        NearaLog.session.info("Gamepad client sender stopped")
    }

    func stopKeyboardSender(sendRelease: Bool = true) {
        guard let sender = sessionKeyboardSender else { return }

        if sendRelease && sender.isActive { sender.releaseAll() }

        sessionKeyboardSender = nil
        sender.close()

        NearaLog.session.info("Keyboard client sender stopped")
    }

    func persistPeerSavedGrant(_ newSavedGrant: SessionCapabilities) {
        guard !newSavedGrant.isEmpty, let peerFingerprint = activePeerFingerprint,
            var device = trustedDeviceDirectory.device(fingerprint: peerFingerprint),
            device.savedGrant != newSavedGrant
        else { return }

        do {
            try newSavedGrant.validate()
            let localFP = try localFingerprint()

            device.savedGrant = newSavedGrant

            try TrustedDeviceStore.save(device, localRole: .client, localFingerprint: localFP)

            try trustedDeviceDirectory.upsert(device)
        } catch {
            NearaLog.session.error(
                "Failed to persist peer saved grant: \(String(describing: error), privacy: .public)"
            )
        }
    }

    func releaseRemoteTouches() {
        guard let sender = sessionTouchSender, sender.isActive else { return }

        sender.send([])
    }

    func releaseRemoteKeys() {
        guard let sender = sessionKeyboardSender, sender.isActive else { return }

        sender.releaseAll()
    }

    func releaseRemoteGamepads() {
        gameControllers.stopAllRumble()

        guard let sender = sessionGamepadSender, sender.isActive else { return }

        sender.releaseAll()
    }

    /// The app left the screen. Sound keeps playing, which also keeps the app
    /// and its connection alive, but nothing is drawn so the picture isn't decoded.
    func enterBackground() {
        sessionVideoPipeline?.setPaused(true)
        sessionActivity?.setVideoPaused(true)
        sendVideoPause(true)
    }

    func enterForeground() {
        sessionAudioPipeline?.resume()
        sessionActivity?.setVideoPaused(false)
        sendVideoPause(false)

        guard let pipeline = sessionVideoPipeline else { return }

        pipeline.setPaused(false)

        // Decoding stopped mid-stream, so the next frame needs a fresh keyframe.
        requestVideoRecovery(context: pipeline.context)
    }

    private func sendVideoPause(_ paused: Bool) {
        guard trustOperationsAvailable, trustedConnectionState == .connected,
            case .authorized(let connectionID, let grant) = clientSessionState,
            activeAuthenticatedConnectionID == connectionID
        else { return }

        let message = StreamMessage.control(.videoPause, payload: Data([paused ? 1 : 0]))
        try? sendSessionMessage(message, connectionID: connectionID, sessionID: grant.sessionID)
    }

    /// Ends the session and lets go of everything still held on the Mac.
    func disconnectSession() {
        displayConfigReconnectTask?.cancel()
        displayConfigReconnectTask = nil
        releaseRemoteTouches()
        releaseRemoteKeys()
        releaseRemoteGamepads()
        endAuthorizedSession()
        stopTrustedConnection()
    }

    func startSessionActivity(scope: SessionWorkScope) throws {
        let activity = SessionActivityController(macName: activePeerMacName ?? "Mac")

        let adopted = sessionResources.adopt(activity, scope: scope) { [weak self] activity in
            activity.end()

            if self?.sessionActivity === activity { self?.sessionActivity = nil }
        }

        guard adopted else { throw SessionWorkError.inactiveSession }

        sessionActivity = activity
    }

    func suspendAudioPipeline() { sessionAudioPipeline?.suspend() }

    func closeAudioPipeline() {
        guard let pipeline = sessionAudioPipeline else { return }

        sessionAudioPipeline = nil
        pipeline.close()

        NearaLog.session.info("Audio session pipeline closed")
    }
}
