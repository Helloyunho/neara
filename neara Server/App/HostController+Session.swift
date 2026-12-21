//
//  HostController+Session.swift
//  neara Server
//
//  Created by Helloyunho on 12/5/26.
//

import CoreGraphics
import CoreHID
import CoreMedia
import CoreVideo
import Foundation
import Observation
import ScreenCaptureKit
import Security
import SwiftUI
import os

// MARK: - Session lifecycle

extension HostController {
    // MARK: - Private Methods

    private func concurrencyActiveSessions() -> [ActiveSessionSummary] {
        peers.values.filter { $0.isInSession || $0.isAwaitingGrantAcknowledgment }.sorted {
            if $0.sessionStartedSequence != $1.sessionStartedSequence {
                return $0.sessionStartedSequence < $1.sessionStartedSequence
            }
            return $0.connectedSequence < $1.connectedSequence
        }.map { peer in
            ActiveSessionSummary(
                connectionID: peer.connectionID, fingerprint: peer.fingerprint,
                deviceName: peer.session?.peer.card.deviceName ?? peer.device.card.deviceName)
        }
    }

    private func sendSessionDenial(
        request: SessionRequest, reason: SessionDenialReason, busyDeviceName: String? = nil,
        on connectionID: UUID
    ) throws {
        let denial = SessionDenial(
            version: 1, requestID: request.requestID, pairingRequestID: request.pairingRequestID,
            reason: reason, busyDeviceName: busyDeviceName)

        let denialPayload = try denial.serialize()

        let message = StreamMessage.control(.sessionDenied, payload: denialPayload)

        server.send(message.serialize(), on: connectionID)
    }

    @discardableResult private func startSessionApprovalTimeout(requestID: UUID, for peer: HostPeer)
        -> ContinuousClock.Instant
    {
        let connectionID = peer.connectionID

        return peer.sessionApprovalTimer.arm(duration: .seconds(60)) { [weak self, weak peer] in
            guard let self, let peer, self.peers[connectionID] === peer,
                case .awaitingApproval(let pendingConnectionID, let request) = peer
                    .sessionAuthorizer.state, pendingConnectionID == connectionID,
                request.requestID == requestID
            else { return }

            self.resolveApproval(id: requestID, connectionID: connectionID, answer: .timedOut)
        }
    }

    private func performApproveSession(
        requestID: UUID, for peer: HostPeer, capabilities: SessionCapabilities
    ) {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified,
            case .awaitingApproval(let pendingConnectionID, let request) = peer.sessionAuthorizer
                .state,
            pendingConnectionID == connectionID, request.requestID == requestID
        else { return }

        guard peer.sessionApprovalTimer.isBeforeDeadline else {
            performDenySession(requestID: requestID, for: peer, reason: .timedOut)
            return
        }

        let concurrencyDecision = ConcurrentSessionPolicy.decide(
            requesterFingerprint: peer.fingerprint,
            allowConcurrent: settings.allowConcurrentSessions, active: concurrencyActiveSessions())

        if case .busy(let busyDeviceName) = concurrencyDecision {
            performDenySession(
                requestID: requestID, for: peer, reason: .busy, busyDeviceName: busyDeviceName)
            return
        }

        do {
            try completeSessionApproval(
                requestID: requestID, for: peer, capabilities: capabilities,
                persistGrantFor: trustedDeviceDirectory.device(fingerprint: peer.fingerprint))
        } catch {
            disconnectPeer(connectionID: connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    private func completeSessionApproval(
        requestID: UUID, for peer: HostPeer, capabilities: SessionCapabilities,
        persistGrantFor device: TrustedDevice?
    ) throws {
        let connectionID = peer.connectionID
        let grant = try peer.sessionAuthorizer.approve(
            requestID: requestID, on: connectionID, capabilities: capabilities)

        if let device {
            let updatedSavedGrant = PermissionCeiling.approve(
                requested: grant.grantedCapabilities, savedGrant: device.savedGrant)

            if updatedSavedGrant != device.savedGrant {
                let updated = try persistSavedGrant(updatedSavedGrant, for: device)

                NearaLog.session.info(
                    "Saved grant updated: \(updated.savedGrant.rawValue, privacy: .public)")
            }
        }

        let payload = try grant.serialize()
        let message = StreamMessage.control(.sessionGrant, payload: payload)
        peer.pendingSessionBaseCapabilities = nil
        peer.pendingSessionExtraCapabilities = nil
        peer.sessionApprovalTimer.cancel()

        nextPeerSequence &+= 1
        peer.sessionStartedSequence = nextPeerSequence

        startGrantHandshakeTimeout(
            for: peer,
            context: SessionContext(connectionID: connectionID, sessionID: grant.sessionID))

        server.send(message.serialize(), on: connectionID)

        NearaLog.session.info(
            "Session approved for \(peer.device.card.deviceName) (sessionID: \(grant.sessionID.uuidString, privacy: .public), capabilities: \(grant.grantedCapabilities.rawValue, privacy: .public))"
        )
    }

    private func performDenySession(
        requestID: UUID, for peer: HostPeer, reason: SessionDenialReason = .declined,
        busyDeviceName: String? = nil
    ) {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified,
            case .awaitingApproval(let pendingConnectionID, let request) = peer.sessionAuthorizer
                .state,
            pendingConnectionID == connectionID, request.requestID == requestID
        else { return }

        do {
            let effectiveReason: SessionDenialReason
            let effectiveBusyName: String?

            if peer.sessionApprovalTimer.isBeforeDeadline {
                effectiveReason = reason
                effectiveBusyName = reason == .busy ? busyDeviceName : nil
            } else {
                effectiveReason = .timedOut
                effectiveBusyName = nil
            }

            try peer.sessionAuthorizer.decline(requestID: requestID, on: connectionID)

            peer.pendingSessionBaseCapabilities = nil
            peer.pendingSessionExtraCapabilities = nil
            peer.sessionApprovalTimer.cancel()

            try sendSessionDenial(
                request: request, reason: effectiveReason, busyDeviceName: effectiveBusyName,
                on: connectionID)

            NearaLog.session.info(
                "Session denied for \(peer.device.card.deviceName): \(effectiveReason.rawValue, privacy: .public)"
            )

        } catch {
            disconnectPeer(connectionID: connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    private func handleAuthorizedSessionMessage(_ message: StreamMessage, for peer: HostPeer) throws
    {
        peer.session?.noteClientActivity()

        switch message.type {
        case .touchInput:
            guard let session = peer.session else { throw SessionAuthorizationError.invalidState }

            try session.handleTouchInput(message)

        case .stylusInput:
            guard let session = peer.session else { throw SessionAuthorizationError.invalidState }

            try session.handleStylusInput(message)

        case .mouseInput:
            guard let session = peer.session else { throw SessionAuthorizationError.invalidState }

            try session.handleMouseInput(message)

        case .gamepadInput:
            guard let session = peer.session else { throw SessionAuthorizationError.invalidState }

            try session.handleGamepadInput(message)

        case .requestKeyframe:
            guard message.payload.isEmpty else { throw SessionAuthorizationError.invalidMessage }

            NearaLog.session.debug("Gate: incoming keyframe request allowed")
            peer.session?.requestKeyframe()

        case .keyboardInput:
            guard let session = peer.session else { throw SessionAuthorizationError.invalidState }

            try session.handleKeyboardInput(message.payload)

        case .latencyProbe: peer.session?.handleLatencyProbe(message)

        case .videoFeedback:
            guard let feedback = VideoFeedback.deserialize(message.payload) else {
                throw SessionAuthorizationError.invalidMessage
            }

            peer.session?.handleVideoFeedback(feedback)

        case .permissionChangeRequest:
            try receivePermissionChangeRequest(message.payload, for: peer)

        case .displayConfigurationRequest:
            try receiveDisplayConfigurationRequest(message.payload, for: peer)

        case .clientClipboard: try receiveClipboard(message.payload)

        case .fileOffer, .fileChunk, .fileCancel: try receiveFileMessage(message, for: peer)

        case .clientFileStatus: try receiveClientFileStatus(message.payload, for: peer)

        case .videoPause:
            guard message.payload.count == 1, let byte = message.payload.first, byte <= 1 else {
                throw SessionAuthorizationError.invalidMessage
            }

            peer.session?.setVideoPaused(byte == 1)

        case .macUnlockChallengeRequest:
            try receiveMacUnlockChallengeRequest(message.payload, for: peer)

        case .macUnlockProof:
            let payload = message.payload

            Task { @MainActor [weak self, weak peer] in
                guard let self, let peer else { return }

                do { try await self.receiveMacUnlockProof(payload, for: peer) } catch {
                    NearaLog.network.warning(
                        "Gate: unlock proof rejected: \(String(describing: error), privacy: .public)"
                    )
                    self.disconnectPeer(
                        connectionID: peer.connectionID, closeTransport: true, reason: .cancelled)
                }
            }

        default: throw SessionAuthorizationError.invalidMessageDirection
        }
    }

    @discardableResult private func activateSessionResources(
        for peer: HostPeer, grant: SessionGrant
    ) throws -> HostSession {
        let connectionID = peer.connectionID

        guard let device = trustedDeviceDirectory.device(fingerprint: peer.fingerprint) else {
            throw SessionAuthorizationError.invalidState
        }
        peer.device = device

        let context = SessionContext(connectionID: connectionID, sessionID: grant.sessionID)
        try peer.sessionResources.begin(context)

        guard server.activateSession(context) else {
            peer.sessionResources.end(context)

            throw SessionAuthorizationError.invalidState
        }

        do {
            guard let scope = server.makeSessionWorkScope(context) else {
                throw SessionAuthorizationError.invalidState
            }

            try scope.checkActive()

            let server = self.server
            let session = HostSession(
                peer: device, grant: grant, scope: scope, settings: settings,
                sendSessionData: { data, context, ticket in
                    server.sendSessionData(data, context: context, ticket: ticket)
                },
                onFatalError: { [weak self] reason in
                    guard let self, let currentPeer = self.peers[context.connectionID],
                        currentPeer.session?.context == context
                    else { return }

                    NearaLog.session.error(
                        "Fatal session error for \(currentPeer.device.card.deviceName): \(reason, privacy: .public)"
                    )

                    self.disconnectPeer(
                        connectionID: context.connectionID, closeTransport: true, reason: .cancelled
                    )
                })

            session.onDisplayChanged = { [weak self, weak peer] applied in
                guard let self, let peer, peer.session?.context == context else { return }

                do {
                    try self.sendDisplayConfigurationApplied(
                        applied, for: peer, sessionID: context.sessionID)
                } catch {
                    NearaLog.display.error(
                        "Failed to notify client of display change: \(String(describing: error), privacy: .public)"
                    )
                }
            }
            session.microphoneSink = microphoneOutput
            peer.session = session

            peer.sessionResources.registerCleanup(context: context) { [weak self, weak peer] in
                if let self, let peer, peer.session === session {
                    self.endPeerSession(peer)
                } else {
                    Task { @MainActor in await session.end() }
                }
            }

            NearaLog.session.info("Fence: session activated")

            return session

        } catch {
            server.revokeSession(context)
            peer.sessionResources.end(context)

            throw error
        }
    }

    private func startGrantHandshakeTimeout(for peer: HostPeer, context: SessionContext) {
        let connectionID = peer.connectionID

        peer.grantHandshakeTimer.arm(duration: .seconds(10)) { [weak self, weak peer] in
            guard let self, let peer, self.peers[connectionID] === peer,
                case .awaitingGrantAcknowledgment(let pendingConnectionID, let grant) = peer
                    .sessionAuthorizer.state, pendingConnectionID == context.connectionID,
                grant.sessionID == context.sessionID
            else { return }

            NearaLog.session.warning(
                "Grant acknowledgment timed out for \(peer.device.card.deviceName)")
            self.disconnectPeer(
                connectionID: connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    // MARK: - Methods

    func receiveSessionRequest(_ payload: Data, for peer: HostPeer) throws {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified,
            let device = trustedDeviceDirectory.device(fingerprint: peer.fingerprint)
        else { throw SessionAuthorizationError.invalidState }

        peer.device = device

        let request = try SessionRequest.deserialize(payload)
        let concurrencyDecision = ConcurrentSessionPolicy.decide(
            requesterFingerprint: peer.fingerprint,
            allowConcurrent: settings.allowConcurrentSessions, active: concurrencyActiveSessions())

        if case .busy(let busyDeviceName) = concurrencyDecision {
            try request.validate(expectedPairingRequestID: device.pairingRequestID)

            try sendSessionDenial(
                request: request, reason: .busy, busyDeviceName: busyDeviceName, on: connectionID)

            NearaLog.session.info("Session denied: busy (\(busyDeviceName ?? "unnamed"))")
            return
        }

        if !CGPreflightScreenCaptureAccess() {
            try request.validate(expectedPairingRequestID: device.pairingRequestID)

            permissionStatus.refresh()

            try sendSessionDenial(
                request: request, reason: .screenRecordingMissing, on: connectionID)

            NearaLog.session.warning("Session denied: Screen Recording permission missing")
            return
        }

        try peer.sessionAuthorizer.receive(request, on: connectionID)

        NearaLog.session.info(
            "Received session request from \(device.card.deviceName) (requested: \(request.requestedCapabilities.rawValue, privacy: .public))"
        )

        let decision = try PermissionCeiling.decide(
            requested: request.requestedCapabilities, savedGrant: device.savedGrant)
        switch decision {
        case .apply(let capabilities):
            peer.pendingSessionBaseCapabilities = nil
            peer.pendingSessionExtraCapabilities = nil

            try completeSessionApproval(
                requestID: request.requestID, for: peer, capabilities: capabilities,
                persistGrantFor: nil)

            NearaLog.session.info("Auto-approved within saved grant")

        case .needsApproval(let requested, let extra):
            peer.pendingSessionBaseCapabilities = requested.intersection(device.savedGrant).union([
                .videoStreaming
            ])
            peer.pendingSessionExtraCapabilities = extra

            let deadline = startSessionApprovalTimeout(requestID: request.requestID, for: peer)

            let approval = PendingApproval(
                id: request.requestID, connectionID: connectionID,
                deviceName: device.card.deviceName, kind: .session, extra: extra, deadline: deadline
            )
            approvalLedger.add(approval)
            permissionPromptNotifier.post(approval)

            NearaLog.session.info(
                "Awaiting host approval for extra capabilities: \(extra.rawValue, privacy: .public)"
            )
        }
    }

    func resolveApproval(id: UUID, connectionID: UUID? = nil, answer: ApprovalAnswer) {
        let resolved: PendingApproval?
        if let connectionID {
            resolved = approvalLedger.resolve(id: id, connectionID: connectionID, answer)
        } else {
            resolved = approvalLedger.resolve(id: id, answer)
        }

        guard let approval = resolved else { return }

        permissionPromptNotifier.remove(id: id)

        guard let peer = peer(for: approval.connectionID) else { return }

        switch approval.kind {
        case .session:
            guard
                case .awaitingApproval(let pendingConnectionID, let request) = peer
                    .sessionAuthorizer.state, pendingConnectionID == peer.connectionID,
                request.requestID == id
            else { return }

            switch answer {
            case .allow(let capabilities):
                let base = peer.pendingSessionBaseCapabilities ?? [.videoStreaming]
                let effective = base.union([.videoStreaming]).union(capabilities).intersection(
                    request.requestedCapabilities)

                performApproveSession(requestID: id, for: peer, capabilities: effective)

            case .deny: performDenySession(requestID: id, for: peer, reason: .declined)

            case .timedOut: performDenySession(requestID: id, for: peer, reason: .timedOut)
            }

        case .permissionChange:
            guard let pending = peer.pendingPermissionChange,
                pending.connectionID == peer.connectionID, pending.request.requestID == id
            else { return }

            switch answer {
            case .allow(let capabilities):
                let effective = pending.baseCapabilities.union([.videoStreaming]).union(
                    capabilities
                ).intersection(pending.request.requested)

                performApprovePermissionChange(requestID: id, for: peer, capabilities: effective)

            case .deny: performDenyPermissionChange(requestID: id, for: peer, outcome: .denied)

            case .timedOut:
                performDenyPermissionChange(requestID: id, for: peer, outcome: .timedOut)
            }
        }
    }

    func sendSessionMessage(_ message: StreamMessage, connectionID: UUID, sessionID: UUID) throws {
        guard trustOperationsAvailable, let peer = peer(for: connectionID), peer.isVerified,
            case .authorized(let authorizedConnectionID, let grant) = peer.sessionAuthorizer.state,
            authorizedConnectionID == connectionID, grant.sessionID == sessionID
        else { throw SessionAuthorizationError.permissionDenied }

        let authorizedMessage = try peer.sessionAuthorizer.authorizeOutgoing(
            message, on: connectionID)

        server.sendSessionData(
            authorizedMessage.serialize(),
            context: SessionContext(connectionID: connectionID, sessionID: sessionID))

        NearaLog.session.debug(
            "Gate: outgoing allowed: \(String(describing: message.type), privacy: .public)")
    }

    func receiveSessionMessage(_ message: StreamMessage, for peer: HostPeer) throws {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified else {
            throw SessionAuthorizationError.invalidState
        }

        if peer.sessionAuthorizer.isDrainingEndedSession(message, on: connectionID) { return }

        let authorizedMessage = try peer.sessionAuthorizer.authorizeIncoming(
            message, on: connectionID)

        try handleAuthorizedSessionMessage(authorizedMessage, for: peer)
    }

    /// Microphone audio is lossy and a few frames outlive a revoked grant,
    /// so a message the gate refuses is dropped instead of ending the connection.
    func receiveMicrophoneMessage(_ message: StreamMessage, for peer: HostPeer) {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified,
            let session = peer.session,
            let authorized = try? peer.sessionAuthorizer.authorizeIncoming(
                message, on: connectionID)
        else { return }

        session.handleMicrophone(authorized)
    }

    func prepareHostForSessionStart(_ session: HostSession) async {
        if let previousEnd = pendingSessionEndTasks[session.peer.fingerprint] {
            await previousEnd.value
        }
    }

    func acceptSessionGrantAck(_ payload: Data, for peer: HostPeer) throws {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified,

            case .awaitingGrantAcknowledgment(let expectedConnectionID, let expectedGrant) = peer
                .sessionAuthorizer.state,

            expectedConnectionID == connectionID
        else { throw SessionAuthorizationError.invalidState }

        guard peer.grantHandshakeTimer.isBeforeDeadline else {
            throw SessionAuthorizationError.timeout
        }

        let acknowledgment = try SessionGrant.deserialize(payload)

        guard acknowledgment == expectedGrant else {
            throw SessionAuthorizationError.requestMismatch
        }

        let readyMessage = StreamMessage.control(
            .sessionReady, payload: try expectedGrant.serialize())

        if peer.sessionStartedSequence == 0 {
            nextPeerSequence &+= 1
            peer.sessionStartedSequence = nextPeerSequence
        }

        _ = try activateSessionResources(for: peer, grant: expectedGrant)

        server.send(readyMessage.serialize(), on: connectionID)

        try peer.sessionAuthorizer.acknowledgeGrant(acknowledgment, on: connectionID)

        peer.grantHandshakeTimer.cancel()

        beginMacUnlockSession(for: peer)
        sendMacUnlockStatus(to: peer)
        sendCurrentClipboard(to: peer)

        NearaLog.session.info(
            "Grant acknowledgment accepted for \(peer.device.card.deviceName); session ready sent, host authorization activated, sessionID: \(expectedGrant.sessionID.uuidString, privacy: .public); awaiting client display configuration"
        )
    }
}
