//
//  HostController+Connection.swift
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

// MARK: - Trusted connection

extension HostController {
    // MARK: - Private Methods

    private func handleTrustedServerEvent(_ event: NearaServerEvent, attemptID: UUID) {
        guard listenerAttemptID == attemptID else { return }

        switch event {
        case .listenerReady:
            guard trustedConnectionState == .connecting else { return }

            syncTrustedConnectionState()

        case .authenticated(let connectionID, let peerFingerprint):
            if provisionalUsesSecondaryChannel, provisionalRequestID != nil,
                provisionalSecondaryConnectionID == nil,
                provisionalPeer?.certificateFingerprint == peerFingerprint
            {
                handleProvisionalSecondaryAuthenticated(
                    connectionID: connectionID, peerFingerprint: peerFingerprint)
                return
            }

            guard trustOperationsAvailable,
                let device = trustedDeviceDirectory.device(fingerprint: peerFingerprint)
            else {
                server.close(connectionID: connectionID, reason: .cancelled)
                return
            }

            if let replacedConnectionID = peerRouter.add(
                connectionID: connectionID, fingerprint: peerFingerprint)
            {
                NearaLog.network.info(
                    "Replacing existing peer connection for \(device.card.deviceName)")
                disconnectPeer(
                    connectionID: replacedConnectionID, closeTransport: true, reason: .cancelled)
            }

            nextPeerSequence &+= 1
            let peer = HostPeer(
                connectionID: connectionID, fingerprint: peerFingerprint, device: device,
                connectedSequence: nextPeerSequence)

            peers[connectionID] = peer
            syncTrustedConnectionState()
            startReconnectTimeout(for: peer, attemptID: attemptID)

        case .message(let message, let connectionID):
            if provisionalUsesSecondaryChannel, provisionalSecondaryConnectionID == connectionID {
                handleProvisionalSecondaryMessage(message, connectionID: connectionID)
                return
            }

            guard let peer = peer(for: connectionID) else {
                NearaLog.network.warning(
                    "Dropped message for unknown connection: \(connectionID.uuidString, privacy: .public)"
                )
                return
            }

            handlePeerMessage(message, for: peer)

        case .terminated(let connectionID, let wasAuthenticated, let reason):
            if let connectionID {
                if provisionalUsesSecondaryChannel, provisionalSecondaryConnectionID == connectionID
                {
                    handleProvisionalSecondaryTerminated(connectionID: connectionID)
                    return
                }

                if peers[connectionID] != nil {
                    NearaLog.network.info(
                        "Peer terminated: id=\(connectionID.uuidString, privacy: .public) authenticated=\(wasAuthenticated, privacy: .public) reason=\(String(describing: reason), privacy: .public)"
                    )
                    disconnectPeer(
                        connectionID: connectionID, closeTransport: false, reason: reason)
                } else {
                    NearaLog.network.info(
                        "Unknown or replaced peer terminated: id=\(connectionID.uuidString, privacy: .public) authenticated=\(wasAuthenticated, privacy: .public) reason=\(String(describing: reason), privacy: .public)"
                    )
                }
                return
            }

            NearaLog.network.info(
                "Host listener terminated: reason=\(String(describing: reason), privacy: .public)")

            switch reason {
            case .endOfStream, .cancelled:
                stopTrustedConnection()
                ensureListening()

            case .listenerFailed(let description):
                abortTrustedConnection(reason: description, restartListener: false)

            case .unsupportedProtocolVersion(let peer, let local):
                let message = NearaTransportError.versionMismatchMessage(
                    peerVersion: peer, localVersion: local, localRole: .host)

                abortTrustedConnection(reason: message, isVersionMismatch: true)

            default: abortTrustedConnection(reason: String(describing: reason))
            }
        }
    }

    private func handlePeerMessage(_ message: StreamMessage, for peer: HostPeer) {
        do {
            guard trustOperationsAvailable, peers[peer.connectionID] === peer else {
                throw SessionAuthorizationError.invalidState
            }

            switch message.type {
            case .reconnectRequest:
                let request = try ReconnectHandshake.decode(message.payload)

                try acceptReconnectHandshake(request, for: peer)

            case .sessionRequest: try receiveSessionRequest(message.payload, for: peer)

            case .videoConfiguration, .videoFrame, .audioConfiguration, .audioFrame, .latencyProbe,
                .latencyProbeReply, .touchInput, .stylusInput, .mouseInput, .keyboardInput,
                .gamepadInput,
                .gamepadRumble, .requestKeyframe, .videoFeedback, .permissionChangeRequest,
                .permissionChangeResult,
                .displayConfigurationRequest, .displayConfigurationApplied, .macUnlockStatus,
                .macUnlockChallengeRequest, .macUnlockChallenge, .macUnlockProof, .macUnlockResult,
                .clientClipboard, .hostClipboard, .fileOffer, .fileStatus, .fileChunk, .fileCancel,
                .videoPause, .hostFileOffer, .clientFileStatus, .hostFileChunk, .hostFileCancel:

                try receiveSessionMessage(message, for: peer)

            case .microphoneConfiguration, .microphoneFrame:
                receiveMicrophoneMessage(message, for: peer)

            case .sessionEnd: try receiveSessionEnd(message.payload, for: peer)

            case .sessionEndAck: try receiveSessionEndAck(message.payload, for: peer)

            case .sessionGrantAck: try acceptSessionGrantAck(message.payload, for: peer)

            default: throw SessionAuthorizationError.invalidMessage
            }

        } catch {
            NearaLog.network.warning(
                "Gate: incoming rejected for \(peer.device.card.deviceName): \(String(describing: error), privacy: .public)"
            )
            disconnectPeer(
                connectionID: peer.connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    private func acceptReconnectHandshake(_ request: ReconnectHandshake, for peer: HostPeer) throws
    {
        guard peers[peer.connectionID] === peer, !peer.isVerified,
            peer.reconnectTimer.isBeforeDeadline
        else { throw ReconnectError.invalidState }

        guard let device = trustedDeviceDirectory.device(fingerprint: peer.fingerprint) else {
            throw ReconnectError.missingTrustedPeer
        }

        guard request.pairingRequestID == device.pairingRequestID else {
            throw ReconnectError.trustRelationshipMismatch
        }

        let fingerprint = try localFingerprint()

        try device.validate(localRole: .host, localFingerprint: fingerprint)

        guard request.hostFingerprint == fingerprint, request.clientFingerprint == peer.fingerprint
        else { throw ReconnectError.identityMismatch }

        let ackHandshake = ReconnectHandshake(
            version: request.version, pairingRequestID: request.pairingRequestID,
            connectionNonce: request.connectionNonce, hostFingerprint: request.hostFingerprint,
            clientFingerprint: peer.fingerprint, buildInfo: .current())

        let payload = try JSONEncoder().encode(ackHandshake)

        let acknowledgment = StreamMessage.control(.reconnectAck, payload: payload)

        peer.device = device
        peer.buildInfo = request.buildInfo

        if let info = request.buildInfo {
            NearaLog.network.info("\(info.logDescription, privacy: .public)")
        } else {
            NearaLog.network.info("Peer sent no build info (legacy)")
        }

        peer.expectedReconnectHandshake = request
        peer.reconnectTimer.cancel()

        try peer.sessionAuthorizer.activate(
            connectionID: peer.connectionID, pairingRequestID: request.pairingRequestID)

        peer.isVerified = true
        syncTrustedConnectionState()

        server.send(acknowledgment.serialize(), on: peer.connectionID)

        NearaLog.network.info("Remembered client authenticated: \(device.card.deviceName)")
    }

    private func startReconnectTimeout(for peer: HostPeer, attemptID: UUID) {
        let connectionID = peer.connectionID

        peer.reconnectTimer.arm(duration: .seconds(10)) { [weak self, weak peer] in
            guard let self, let peer, self.listenerAttemptID == attemptID,
                self.peers[connectionID] === peer, !peer.isVerified
            else { return }

            NearaLog.network.warning("Reconnection timed out for \(peer.device.card.deviceName)")
            self.disconnectPeer(
                connectionID: connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    // MARK: - Methods

    func ensureListening() {
        guard identityState == .ready, trustOperationsAvailable else { return }

        if !doorbellListener.isRunning { startDoorbellListener() }

        guard trustedConnectionState == .disconnected, provisionalRequestID == nil,
            !isPreparingConnection
        else { return }

        startTrustedListener()
    }

    func startTrustedListener() {
        guard let localIdentity, trustedConnectionState == .disconnected,
            provisionalRequestID == nil, trustOperationsAvailable
        else { return }

        syncAllowedClientFingerprints()

        let attemptID = UUID()

        listenerAttemptID = attemptID
        trustedConnectionState = .connecting

        completedFinalization = nil

        let configuration = NearaServerConfiguration(
            sendsInitialDiagnostic: false, advertisesBonjourService: true,
            doorbellPort: doorbellPort,

            onEvent: { [weak self] event in
                self?.handleTrustedServerEvent(event, attemptID: attemptID)
            })

        let allowedStore = allowedClientFingerprints

        do {
            try server.start(
                port: ManualMac.defaultPort, identity: localIdentity,
                allowedClientFingerprints: { allowedStore.snapshot() }, configuration: configuration
            )

        } catch {
            abortTrustedConnection(reason: error.localizedDescription, restartListener: false)
        }
    }

    func syncTrustedConnectionState() {
        guard listenerAttemptID != nil else { return }

        switch trustedConnectionState {
        case .disconnected, .failed: return
        case .connecting, .listening, .authenticating, .verifyingTrust, .connected: break
        }

        if peers.values.contains(where: \.isVerified) {
            trustedConnectionState = .connected
        } else if !peers.isEmpty {
            trustedConnectionState = .verifyingTrust
        } else {
            trustedConnectionState = .listening
        }
    }

    func disconnectPeer(
        connectionID: UUID, closeTransport: Bool,
        reason: NearaServerEvent.TerminationReason = .cancelled
    ) {
        peerRouter.remove(connectionID: connectionID)

        if let peer = peers.removeValue(forKey: connectionID) {
            invalidatePeerAuthorization(peer)
        } else {
            for approval in approvalLedger.removeAll(for: connectionID) {
                permissionPromptNotifier.remove(id: approval.id)
            }
        }

        if closeTransport { server.close(connectionID: connectionID, reason: reason) }

        syncTrustedConnectionState()
    }

    func stopTrustedConnection() {
        if provisionalUsesSecondaryChannel { abortProvisionalPairing() }

        invalidateAllPeerAuthorizations()

        listenerAttemptID = nil
        isVersionMismatchFailure = false
        trustedConnectionState = .disconnected

        server.stop()
    }

    func abortTrustedConnection(
        reason: String, isVersionMismatch: Bool = false, restartListener: Bool = true
    ) {
        stopTrustedConnection()

        NearaLog.network.error(
            "Trusted listener failed: \(String(describing: reason), privacy: .public)")

        if restartListener {
            ensureListening()
        } else {
            isVersionMismatchFailure = isVersionMismatch
            trustedConnectionState = .failed(reason)
        }
    }
}
