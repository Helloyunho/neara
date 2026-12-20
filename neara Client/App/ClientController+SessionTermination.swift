//
//  ClientController+SessionTermination.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import os

extension ClientController {
    // MARK: - Private Methods

    private func sendTerminationMessage(
        _ termination: SessionEnd, type: MessageType, connectionID: UUID
    ) throws {
        guard type == .sessionEnd || type == .sessionEndAck else {
            throw SessionAuthorizationError.invalidMessage
        }

        guard trustOperationsAvailable, trustedConnectionState == .connected,
            activeAuthenticatedConnectionID == connectionID
        else { throw SessionAuthorizationError.invalidState }

        let payload = try termination.serialize()
        let message = StreamMessage.control(type, payload: payload)

        connection.send(message.serialize(), on: connectionID)
    }

    private func rememberEndedSession(_ grant: SessionGrant, on connectionID: UUID) {
        endedSessionDrain = EndedSessionDrain(
            connectionID: connectionID, grant: grant, localRole: .client, endedAt: .now)
    }

    private func startSessionTerminationTimeout(termination: SessionEnd, connectionID: UUID) {
        sessionTerminationTimer.arm(duration: .seconds(5)) { [weak self] in
            guard let self, self.activeAuthenticatedConnectionID == connectionID,
                case .terminating(let expectedConnectionID, _, let expectedTermination) = self
                    .clientSessionState, expectedConnectionID == connectionID,
                expectedTermination == termination
            else { return }

            self.abortTrustedConnection(reason: "Session termination timed out")
        }
    }

    func requestVideoRecovery(context: SessionContext) {
        guard let pipeline = sessionVideoPipeline, pipeline.context == context, pipeline.isActive,
            sessionResources.context == context
        else { return }

        let now = ContinuousClock().now

        if lastKeyframeRequestContext == context, let previous = lastKeyframeRequestTime,
            now < previous.advanced(by: .milliseconds(250))
        {
            return
        }

        lastKeyframeRequestContext = context
        lastKeyframeRequestTime = now

        let message = StreamMessage.control(.requestKeyframe)

        do {
            try sendSessionMessage(
                message, connectionID: context.connectionID, sessionID: context.sessionID)
            NearaLog.session.info("Requested recovery IDR")
        } catch {
            NearaLog.session.warning(
                "Video recovery request rejected: \(String(describing: error), privacy: .public)")
        }
    }

    private func deactivateSessionResources(connectionID: UUID, sessionID: UUID) {
        clearDisplayConfigurationState()

        let context = SessionContext(connectionID: connectionID, sessionID: sessionID)

        connection.revokeSession(context)
        sessionResources.end(context)

        NearaLog.session.info("Fence: session revoked")
    }

    // MARK: - Methods

    func activateSessionResources(connectionID: UUID, grant: SessionGrant) throws {
        let context = SessionContext(connectionID: connectionID, sessionID: grant.sessionID)

        try sessionResources.begin(context)

        guard connection.activateSession(context) else {
            sessionResources.end(context)
            throw SessionAuthorizationError.invalidState
        }

        do {
            guard let scope = connection.makeSessionWorkScope(context) else {
                throw SessionWorkError.inactiveSession
            }

            if grant.grantedCapabilities.contains(.videoStreaming) {
                let pipeline = SessionVideoPipeline(scope: scope) { [weak self] in
                    Task { @MainActor [weak self] in self?.requestVideoRecovery(context: context) }
                }

                let adopted = sessionResources.adopt(pipeline, scope: scope) {
                    [weak self] pipeline in
                    if self?.sessionVideoPipeline === pipeline { self?.sessionVideoPipeline = nil }
                    pipeline.shutdown()
                }

                guard adopted else { throw SessionWorkError.inactiveSession }

                try scope.checkActive()

                sessionVideoPipeline = pipeline

                let statsCollector = SessionStatsCollector(
                    scope: scope, connection: connection, grant: grant, renderer: pipeline.renderer,
                    audioBufferedMsProvider: { [weak self] in
                        guard let audioPipeline = self?.sessionAudioPipeline, audioPipeline.isActive
                        else { return nil }
                        return audioPipeline.bufferedMs
                    },
                    videoFeedbackProvider: { [weak pipeline] in pipeline?.takeFeedback() })

                pipeline.renderer.onFramePresented = { [weak statsCollector] frameTimestamp in
                    statsCollector?.framePresented(frameTimestamp: frameTimestamp)
                }

                connection.installVideoFastPath(
                    NearaConnection.VideoFastPath(
                        context: context, grant: grant,
                        onVideoMessage: { [weak pipeline] message in
                            pipeline?.receiveOffMain(message) ?? false
                        },
                        onVideoDropped: { [weak pipeline] in
                            pipeline?.noteTransportDropOffMain()
                        },
                        onFrameStats: { [weak statsCollector] bytes, timestamp in
                            Task { @MainActor in
                                statsCollector?.recordVideoFrame(
                                    bytes: bytes, frameTimestamp: timestamp)
                            }
                        }))

                let statsAdopted = sessionResources.adopt(statsCollector, scope: scope) {
                    [weak self] collector in
                    collector.close()
                    if self?.sessionStatsCollector === collector {
                        self?.sessionStatsCollector = nil
                    }
                }

                guard statsAdopted else { throw SessionWorkError.inactiveSession }

                try scope.checkActive()

                sessionStatsCollector = statsCollector

                NearaLog.session.info(
                    "Video session pipeline acquired: \(context.sessionID.uuidString, privacy: .public)"
                )
            }

            if grant.grantedCapabilities.contains(.audioStreaming) {
                try startAudioPipeline(scope: scope)
            }

            if grant.grantedCapabilities.contains(.touchInput) {
                try startTouchSender(scope: scope, grant: grant)
            }

            if grant.grantedCapabilities.contains(.keyboardInput) {
                try startKeyboardSender(scope: scope, grant: grant)
            }

            if grant.grantedCapabilities.contains(.gamepad) {
                try startGamepadSender(scope: scope, grant: grant)
            }

            if grant.grantedCapabilities.contains(.clipboard) {
                try startClipboardSync(scope: scope, grant: grant)
            }

            if grant.grantedCapabilities.contains(.fileTransfer) {
                try startFileSender(scope: scope)
                try startFileReceiver(scope: scope)
            }

            try startSessionActivity(scope: scope)
        } catch {
            connection.revokeSession(context)
            sessionResources.end(context)
            throw error
        }

        NearaLog.session.info("Fence: session activated")
    }

    func endAuthorizedSession() {
        guard trustOperationsAvailable, trustedConnectionState == .connected,
            case .authorized(let connectionID, let grant) = clientSessionState,
            activeAuthenticatedConnectionID == connectionID
        else { return }

        let termination = SessionEnd(
            version: 1, sessionID: grant.sessionID, pairingRequestID: grant.pairingRequestID,
            terminationID: UUID(), reason: .userEnded)

        clientSessionState = .terminating(
            connectionID: connectionID, grant: grant, termination: termination)
        activeCapabilities = []
        pendingPermissionChangeRequestIDs.removeAll()
        resetMacUnlock()
        clearDisplayConfigurationState()
        deactivateSessionResources(connectionID: connectionID, sessionID: termination.sessionID)

        do {
            startSessionTerminationTimeout(termination: termination, connectionID: connectionID)
            try sendTerminationMessage(termination, type: .sessionEnd, connectionID: connectionID)
            NearaLog.session.info(
                "Local permissions revoked; waiting for termination acknowledgment")
        } catch { abortTrustedConnection(reason: String(describing: error)) }
    }

    func receiveSessionEnd(_ payload: Data, connectionID: UUID) throws {
        let termination = try SessionEnd.deserialize(payload)

        switch clientSessionState {
        case .authorized(let expectedConnectionID, let grant):
            guard expectedConnectionID == connectionID else {
                throw SessionAuthorizationError.connectionMismatch
            }

            try termination.validate(against: grant)

            rememberEndedSession(grant, on: connectionID)

            clientSessionState = .idle(
                connectionID: connectionID, pairingRequestID: grant.pairingRequestID)
            activeCapabilities = []
            pendingPermissionChangeRequestIDs.removeAll()
            resetMacUnlock()
            clearDisplayConfigurationState()

            sessionStatusMessage = String(
                localized: "Your Mac ended the session.")

        case .terminating(let expectedConnectionID, let grant, _):
            guard expectedConnectionID == connectionID else {
                throw SessionAuthorizationError.connectionMismatch
            }

            guard sessionTerminationTimer.isBeforeDeadline else {
                throw SessionAuthorizationError.timeout
            }

            try termination.validate(against: grant)

            // Preserve our own termination state.
            NearaLog.session.info("Simultaneous termination")

        default: throw SessionAuthorizationError.invalidState
        }

        deactivateSessionResources(connectionID: connectionID, sessionID: termination.sessionID)

        try sendTerminationMessage(termination, type: .sessionEndAck, connectionID: connectionID)
    }

    func receiveSessionEndAck(_ payload: Data, connectionID: UUID) throws {
        guard
            case .terminating(let expectedConnectionID, let grant, let termination) =
                clientSessionState
        else { throw SessionAuthorizationError.invalidState }

        guard expectedConnectionID == connectionID else {
            throw SessionAuthorizationError.connectionMismatch
        }

        guard sessionTerminationTimer.isBeforeDeadline else {
            throw SessionAuthorizationError.timeout
        }

        let acknowledgment = try SessionEnd.deserialize(payload)

        try acknowledgment.validate(against: grant)

        guard acknowledgment == termination else { throw SessionAuthorizationError.requestMismatch }

        sessionTerminationTimer.cancel()

        rememberEndedSession(grant, on: connectionID)

        clientSessionState = .idle(
            connectionID: connectionID, pairingRequestID: grant.pairingRequestID)
        activeCapabilities = []
        pendingPermissionChangeRequestIDs.removeAll()
        resetMacUnlock()
        clearDisplayConfigurationState()

        sessionStatusMessage = String(localized: "See you in a little while!")

        NearaLog.session.info("Termination acknowledged")
    }
}
