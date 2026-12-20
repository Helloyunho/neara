//
//  ClientController+Session.swift
//  neara
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Network
import Observation
import Security
import SwiftUI
import os

// MARK: - Session lifecycle

extension ClientController {
    // MARK: - Private Methods

    private func startSessionRequestTimeout(requestID: UUID, connectionID: UUID) {
        sessionRequestTimer.arm(duration: .seconds(70)) { [weak self] in
            guard let self, self.activeAuthenticatedConnectionID == connectionID,
                case .awaitingApproval(let pendingConnectionID, let request) = self
                    .clientSessionState, pendingConnectionID == connectionID,
                request.requestID == requestID
            else { return }

            self.abortTrustedConnection(reason: "Session request timed out")
        }
    }

    private func handleAuthorizedSessionMessage(_ message: StreamMessage) throws {
        switch message.type {
        case .videoConfiguration, .videoFrame:

            guard let pipeline = sessionVideoPipeline,
                pipeline.context == sessionResources.context,
                pipeline.isActive,
                pipeline.receive(message)
            else { throw SessionAuthorizationError.invalidState }

            if message.type == .videoConfiguration {
                NearaLog.session.info("Video remote configuration received")
            } else if message.type == .videoFrame {
                sessionStatsCollector?.recordVideoFrame(
                    bytes: message.payload.count, frameTimestamp: message.timestamp)
            }

        case .latencyProbeReply:
            guard let stats = sessionStatsCollector, stats.context == sessionResources.context,
                stats.isActive
            else { return }

            stats.receiveLatencyProbeReply(message)

        case .gamepadRumble:
            guard let rumble = GamepadRumble.deserialize(message.payload) else {
                throw SessionAuthorizationError.invalidMessage
            }

            if sessionGamepadSender?.isActive == true { gameControllers.applyRumble(rumble) }

        case .audioConfiguration, .audioFrame:

            guard let pipeline = sessionAudioPipeline,
                pipeline.context == sessionResources.context,
                pipeline.isActive
            else { return }

            guard pipeline.receive(message) else {
                NearaLog.session.error("Closing audio pipeline after decode error")

                closeAudioPipeline()
                return
            }

            if message.type == .audioConfiguration {
                NearaLog.session.info("Audio remote configuration received")
            }

        case .permissionChangeResult: try acceptPermissionChangeResult(message.payload)

        case .displayConfigurationApplied: try acceptDisplayConfigurationApplied(message.payload)

        case .hostClipboard:
            guard let text = ClipboardText.text(from: message.payload) else {
                throw SessionAuthorizationError.invalidMessage
            }

            sessionClipboard?.write(text)

        case .fileStatus: sessionFileSender?.handle(try FileStatus.deserialize(message.payload))

        case .hostFileOffer, .hostFileChunk, .hostFileCancel: try receiveHostFileMessage(message)

        case .macUnlockStatus: try acceptMacUnlockStatus(message.payload)

        case .macUnlockChallenge: try acceptMacUnlockChallenge(message.payload)

        case .macUnlockResult: try acceptMacUnlockResult(message.payload)

        default: throw SessionAuthorizationError.invalidMessageDirection
        }
    }

    private func receiveHostFileMessage(_ message: StreamMessage) throws {
        guard let context = sessionResources.context, let receiver = sessionFileReceiver else {
            throw SessionAuthorizationError.invalidState
        }

        let status: FileStatus?

        switch message.type {
        case .hostFileOffer:
            status = receiver.receive(try FileOffer.deserialize(message.payload))

        case .hostFileChunk:
            guard let chunk = FileChunk.deserialize(message.payload) else {
                throw SessionAuthorizationError.invalidMessage
            }

            status = receiver.receive(chunk)

        case .hostFileCancel:
            receiver.cancel(try FileCancel.deserialize(message.payload).transferID)
            status = nil

        default: throw SessionAuthorizationError.invalidMessage
        }

        guard let status else { return }

        try sendSessionMessage(
            .control(.clientFileStatus, payload: try status.serialize()),
            connectionID: context.connectionID, sessionID: context.sessionID)
    }

    private func startGrantHandshakeTimeout(context: SessionContext) {
        grantHandshakeTimer.arm(duration: .seconds(10)) { [weak self] in
            guard let self, self.activeAuthenticatedConnectionID == context.connectionID,
                case .awaitingSessionReady(let connectionID, let grant) = self.clientSessionState,
                connectionID == context.connectionID, grant.sessionID == context.sessionID
            else { return }

            self.abortTrustedConnection(reason: "Session readiness timed out")
        }
    }

    // MARK: - Methods

    func requestSession(capabilities: SessionCapabilities) {
        guard trustOperationsAvailable, trustedConnectionState == .connected,

            case .idle(let connectionID, let pairingRequestID) = clientSessionState,

            activeAuthenticatedConnectionID == connectionID
        else { return }

        do {
            try capabilities.validate()

            let request = SessionRequest(
                version: 1, requestID: UUID(), pairingRequestID: pairingRequestID,
                requestedCapabilities: capabilities)
            try request.validate(expectedPairingRequestID: pairingRequestID)
            let payload = try request.serialize()
            let message = StreamMessage.control(.sessionRequest, payload: payload)

            clientSessionState = .awaitingApproval(connectionID: connectionID, request: request)
            handleSessionAwaitingApproval()
            startSessionRequestTimeout(requestID: request.requestID, connectionID: connectionID)
            connection.send(message.serialize(), on: connectionID)

            NearaLog.session.info("Request sent; waiting for Mac approval")

        } catch { abortTrustedConnection(reason: String(describing: error)) }
    }

    func invalidateClientSession() {
        clientSessionState = .unavailable
        endedSessionDrain = nil
        activeCapabilities = []
        pendingPermissionChangeRequestIDs.removeAll()
        resetMacUnlock()
        clearDisplayConfigurationState()

        connection.revokeAllSessions()

        sessionResources.endAll()

        sessionRequestTimer.cancel()
        sessionTerminationTimer.cancel()
        grantHandshakeTimer.cancel()

        sessionStatusMessage = nil

        NearaLog.session.info("Client session invalidated")
    }

    func acceptSessionGrant(_ payload: Data, connectionID: UUID) throws {
        guard trustOperationsAvailable, trustedConnectionState == .connected,
            activeAuthenticatedConnectionID == connectionID,
            case .awaitingApproval(let expectedConnectionID, let request) = clientSessionState,
            expectedConnectionID == connectionID
        else { throw SessionAuthorizationError.invalidState }

        guard sessionRequestTimer.isBeforeDeadline else { throw SessionAuthorizationError.timeout }

        let grant = try SessionGrant.deserialize(payload)
        try grant.validate(against: request)

        let acknowledgment = StreamMessage.control(.sessionGrantAck, payload: try grant.serialize())
        sessionRequestTimer.cancel()

        clientSessionState = .awaitingSessionReady(connectionID: connectionID, grant: grant)
        clearConnectFlowOnSessionAccepted()
        startGrantHandshakeTimeout(
            context: SessionContext(connectionID: connectionID, sessionID: grant.sessionID))
        connection.send(acknowledgment.serialize(), on: connectionID)

        sessionStatusMessage = nil

        NearaLog.session.info("Grant validated; acknowledgment sent; awaiting host readiness")
    }

    func acceptSessionDenial(_ payload: Data, connectionID: UUID) throws {
        guard trustOperationsAvailable, trustedConnectionState == .connected,
            activeAuthenticatedConnectionID == connectionID,
            case .awaitingApproval(let pendingConnectionID, let request) = clientSessionState,
            pendingConnectionID == connectionID
        else { throw SessionAuthorizationError.invalidState }
        guard sessionRequestTimer.isBeforeDeadline else { throw SessionAuthorizationError.timeout }

        let denial = try SessionDenial.deserialize(payload)
        try denial.validate(against: request)

        sessionRequestTimer.cancel()

        clientSessionState = .idle(
            connectionID: connectionID, pairingRequestID: request.pairingRequestID)

        switch denial.reason {
        case .declined:
            sessionStatusMessage = String(
                localized: "Maybe another time. Your Mac declined the session.")

        case .timedOut:
            sessionStatusMessage = String(localized: "Your request expired. You can try again.")

        case .busy:
            if let busyDeviceName = denial.busyDeviceName, !busyDeviceName.isEmpty {
                sessionStatusMessage = String(
                    localized: "In use by \(busyDeviceName).",
                    comment: "The argument is the name of the device using the Mac.")
            } else {
                sessionStatusMessage = String(localized: "Your Mac is currently busy.")
            }

        case .screenRecordingMissing:
            sessionStatusMessage = String(localized: "Your Mac needs Screen Recording permission.")
        }

        NearaLog.session.info("Session denied: \(denial.reason.rawValue, privacy: .public)")

        handleSessionDenied(denial)
    }

    func sendSessionMessage(_ message: StreamMessage, connectionID: UUID, sessionID: UUID) throws {
        guard trustOperationsAvailable, trustedConnectionState == .connected,
            activeAuthenticatedConnectionID == connectionID,
            case .authorized(let authorizedConnectionID, let grant) = clientSessionState,
            authorizedConnectionID == connectionID, grant.sessionID == sessionID
        else { throw SessionAuthorizationError.permissionDenied }

        let authorizedMessage = try clientSessionState.authorizeOutgoing(message, on: connectionID)

        connection.sendSessionData(
            authorizedMessage.serialize(),
            context: SessionContext(connectionID: connectionID, sessionID: sessionID))

        NearaLog.session.debug(
            "Gate: outgoing allowed: \(String(describing: message.type), privacy: .public)")
    }

    func receiveSessionMessage(_ message: StreamMessage, connectionID: UUID) throws {
        guard trustOperationsAvailable, trustedConnectionState == .connected,
            activeAuthenticatedConnectionID == connectionID
        else { throw SessionAuthorizationError.invalidState }

        if clientSessionState.isDrainingEndedSession(message, on: connectionID)
            || endedSessionDrain?.drains(message, on: connectionID) == true
        {
            return
        }

        let authorizedMessage = try clientSessionState.authorizeIncoming(message, on: connectionID)

        try handleAuthorizedSessionMessage(authorizedMessage)
    }

    func acceptSessionReady(_ payload: Data, connectionID: UUID) throws {
        guard trustOperationsAvailable, trustedConnectionState == .connected,
            activeAuthenticatedConnectionID == connectionID,
            case .awaitingSessionReady(let expectedConnectionID, let expectedGrant) =
                clientSessionState,
            expectedConnectionID == connectionID
        else { throw SessionAuthorizationError.invalidState }

        guard grantHandshakeTimer.isBeforeDeadline else { throw SessionAuthorizationError.timeout }

        let readyGrant = try SessionGrant.deserialize(payload)
        guard readyGrant == expectedGrant else { throw SessionAuthorizationError.requestMismatch }

        try activateSessionResources(connectionID: connectionID, grant: expectedGrant)

        grantHandshakeTimer.cancel()

        clientSessionState = .authorized(connectionID: connectionID, grant: expectedGrant)
        clearConnectFlowOnSessionAccepted()

        activeCapabilities = expectedGrant.grantedCapabilities
        let updatedPeerGrant = PermissionCeiling.approve(
            requested: expectedGrant.grantedCapabilities, savedGrant: peerSavedGrant)
        peerSavedGrant = updatedPeerGrant
        persistPeerSavedGrant(updatedPeerGrant)

        sessionStatusMessage = nil

        NearaLog.session.info(
            "Host readiness accepted; client authorization activated; sessionID=\(expectedGrant.sessionID.uuidString, privacy: .public)"
        )

        sendDisplayConfigurationRequest(force: true)
    }
}
