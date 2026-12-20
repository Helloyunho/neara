//
//  ClientController+Connection.swift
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

// MARK: - Trusted connection

extension ClientController {
    // MARK: - Private Methods

    private func sendReconnectHandshake(connectionID: UUID) throws {
        guard let expectedReconnectHandshake,

            activeAuthenticatedConnectionID == connectionID,

            trustedConnectionState == .verifyingTrust
        else { throw ReconnectError.invalidState }

        let payload = try JSONEncoder().encode(expectedReconnectHandshake)
        let message = StreamMessage.control(.reconnectRequest, payload: payload)
        connection.send(message.serialize(), on: connectionID)

        NearaLog.network.info("Reconnection request sent")
    }

    private func handleTrustedMessage(_ message: StreamMessage, connectionID: UUID) {
        do {
            guard trustOperationsAvailable, activeAuthenticatedConnectionID == connectionID else {
                throw SessionAuthorizationError.invalidState
            }

            switch message.type {
            case .reconnectAck:
                let acknowledgment = try ReconnectHandshake.decode(message.payload)

                try acceptReconnectAcknowledgment(acknowledgment, connectionID: connectionID)

            case .sessionGrant: try acceptSessionGrant(message.payload, connectionID: connectionID)

            case .sessionDenied:
                try acceptSessionDenial(message.payload, connectionID: connectionID)

            case .diagnostic:
                guard trustedConnectionState == .connected, message.payload.count <= 4096 else {
                    throw SessionAuthorizationError.invalidState
                }

                if let text = String(data: message.payload, encoding: .utf8) {
                    NearaLog.network.info("Peer text message: \(text)")
                }

            case .videoConfiguration, .videoFrame, .audioConfiguration, .audioFrame, .latencyProbe,
                .latencyProbeReply, .touchInput, .stylusInput, .mouseInput, .keyboardInput,
                .gamepadInput,
                .gamepadRumble, .requestKeyframe, .videoFeedback, .permissionChangeRequest,
                .permissionChangeResult,
                .displayConfigurationRequest, .displayConfigurationApplied, .macUnlockStatus,
                .macUnlockChallengeRequest, .macUnlockChallenge, .macUnlockProof, .macUnlockResult,
                .clientClipboard, .hostClipboard, .fileOffer, .fileStatus, .fileChunk, .fileCancel,
                .videoPause, .hostFileOffer, .clientFileStatus, .hostFileChunk, .hostFileCancel:

                try receiveSessionMessage(message, connectionID: connectionID)

            case .sessionEnd: try receiveSessionEnd(message.payload, connectionID: connectionID)

            case .sessionEndAck:
                try receiveSessionEndAck(message.payload, connectionID: connectionID)

            case .sessionReady: try acceptSessionReady(message.payload, connectionID: connectionID)

            default: throw SessionAuthorizationError.invalidMessage
            }

        } catch {
            NearaLog.network.warning(
                "Gate: incoming rejected: \(String(describing: error), privacy: .public)")
            abortTrustedConnection(reason: String(describing: error))
        }
    }

    private func acceptReconnectAcknowledgment(
        _ acknowledgment: ReconnectHandshake, connectionID: UUID
    ) throws {
        guard activeAuthenticatedConnectionID == connectionID,

            trustedConnectionState == .verifyingTrust,

            reconnectTimer.isBeforeDeadline,

            let expectedReconnectHandshake
        else { throw ReconnectError.invalidState }

        guard acknowledgment.matchesIdentity(of: expectedReconnectHandshake),
            let verifiedHostFingerprint = activePeerFingerprint,
            acknowledgment.hostFingerprint == verifiedHostFingerprint
        else { throw ReconnectError.identityMismatch }

        reconnectTimer.cancel()

        self.expectedReconnectHandshake = nil

        if let device = trustedDeviceDirectory.device(fingerprint: verifiedHostFingerprint) {
            peerSavedGrant = device.savedGrant
        }

        peerBuildInfo = acknowledgment.buildInfo

        if let info = acknowledgment.buildInfo {
            NearaLog.network.info("\(info.logDescription, privacy: .public)")
        } else {
            NearaLog.network.info("Peer sent no build info (legacy)")
        }

        clientSessionState = .idle(
            connectionID: connectionID, pairingRequestID: acknowledgment.pairingRequestID)

        trustedConnectionState = .connected
        updateHostDiscoveryState()

        NearaLog.network.info("Remembered host authenticated")

        triggerPendingAutoSessionIfNeeded()
    }

    private func startReconnectTimeout(attemptID: UUID) {
        reconnectTimer.arm(duration: .seconds(10)) { [weak self] in
            guard let self, self.reconnectAttemptID == attemptID,
                self.trustedConnectionState != .connected
            else { return }

            self.abortTrustedConnection(
                reason: "Reconnection timed out",
                issue: self.activeConnectFlowName().map { .unreachable(macName: $0) })
        }
    }

    private func connectToTrustedDevice(_ device: TrustedDevice) {
        guard trustOperationsAvailable, let localIdentity, trustedConnectionState == .disconnected,
            provisionalRequestID == nil
        else { return }

        let fallbackHost: String
        let fallbackPort: UInt16

        if let manualEndpoint = device.manualEndpoint {
            fallbackHost = manualEndpoint.host
            fallbackPort = manualEndpoint.port
        } else if let host = device.card.host, let port = device.card.port,
            port == ManualMac.defaultPort || port == 49321
        {
            fallbackHost = DebugHostOverride.resolve(host)
            fallbackPort = ManualMac.defaultPort
        } else {
            abortTrustedConnection(reason: "Invalid remembered host endpoint")
            return
        }

        do {
            let fingerprint = try localFingerprint()

            try device.validate(localRole: .client, localFingerprint: fingerprint)

            let handshake = ReconnectHandshake(
                version: 1, pairingRequestID: device.pairingRequestID,
                connectionNonce: try PairingSecret.generate(), hostFingerprint: device.fingerprint,
                clientFingerprint: fingerprint, buildInfo: .current())
            try handshake.validate()

            expectedReconnectHandshake = handshake

            let attemptID = UUID()

            reconnectAttemptID = attemptID
            trustedConnectionState = .connecting
            completedFinalization = nil

            let expectedHostFingerprint = device.fingerprint

            let useWiFiOnly = preferWiFiOnNextConnect
            preferWiFiOnNextConnect = false

            if let match = hostDiscovery.matchingHost(forFingerprint: expectedHostFingerprint) {
                openTrustedConnection(
                    endpoint: match.endpoint, source: .localNetwork, attemptID: attemptID,
                    identity: localIdentity, expectedHostFingerprint: expectedHostFingerprint,
                    requiredInterface: useWiFiOnly ? nil : match.wiredInterface)
                return
            }

            pendingDiscoveryConnection = PendingDiscoveryConnection(
                attemptID: attemptID, fallbackHost: fallbackHost, fallbackPort: fallbackPort,
                identity: localIdentity, expectedHostFingerprint: expectedHostFingerprint)

            hostDiscovery.start()

            discoveryFallbackTask?.cancel()
            discoveryFallbackTask = Task { @MainActor [weak self] in

                do { try await Task.sleep(for: .seconds(2)) } catch { return }

                guard !Task.isCancelled else { return }

                self?.fallbackToSavedAddressIfPending(attemptID: attemptID)
            }

        } catch { abortTrustedConnection(reason: String(describing: error)) }
    }

    private func fallbackToSavedAddressIfPending(attemptID: UUID) {
        guard let pending = pendingDiscoveryConnection, pending.attemptID == attemptID,
            reconnectAttemptID == attemptID, trustedConnectionState == .connecting
        else { return }

        pendingDiscoveryConnection = nil
        discoveryFallbackTask = nil

        guard let endpointPort = NWEndpoint.Port(rawValue: pending.fallbackPort) else {
            abortTrustedConnection(reason: "Invalid remembered host endpoint")
            return
        }

        openTrustedConnection(
            endpoint: .hostPort(host: NWEndpoint.Host(pending.fallbackHost), port: endpointPort),
            source: .savedAddress, attemptID: pending.attemptID, identity: pending.identity,
            expectedHostFingerprint: pending.expectedHostFingerprint)
    }

    private func openTrustedConnection(
        endpoint: NWEndpoint, source: ConnectionAddressSource, attemptID: UUID,
        identity: SecIdentity, expectedHostFingerprint: Data,
        requiredInterface: NWInterface? = nil
    ) {
        guard reconnectAttemptID == attemptID else { return }

        activeAddressSource = source
        isConnectedOverWired = (requiredInterface != nil)

        let transportHint =
            requiredInterface.map { "wired (\($0.name))" }
            ?? (source == .localNetwork ? "local network service" : "saved address")
        NearaLog.network.info("Bonjour: connecting via \(transportHint, privacy: .public)")

        let configuration = NearaConnectionConfiguration(onEvent: { [weak self] event in
            self?.handleTrustedConnectionEvent(event, attemptID: attemptID)
        })

        startReconnectTimeout(attemptID: attemptID)

        do {
            try connection.connect(
                to: endpoint, identity: identity, expectedHostFingerprint: expectedHostFingerprint,
                requiredInterface: requiredInterface, configuration: configuration)
        } catch {
            abortTrustedConnection(
                reason: String(describing: error),
                issue: activeConnectFlowName().map { .unreachable(macName: $0) })
        }
    }

    private func handleTrustedConnectionEvent(_ event: NearaConnectionEvent, attemptID: UUID) {
        guard reconnectAttemptID == attemptID else { return }

        switch event {
        case .authenticated(let connectionID):
            guard trustedConnectionState == .connecting, trustOperationsAvailable else { return }

            guard reconnectTimer.isBeforeDeadline else {
                abortTrustedConnection(
                    reason: "Reconnection timed out",
                    issue: activeConnectFlowName().map { .unreachable(macName: $0) })

                return
            }

            activeAuthenticatedConnectionID = connectionID
            activePeerFingerprint = expectedReconnectHandshake?.hostFingerprint

            trustedConnectionState = .verifyingTrust

            do {
                try sendReconnectHandshake(connectionID: connectionID)

            } catch { abortTrustedConnection(reason: String(describing: error)) }

        case .videoDropped(let connectionID):
            guard activeAuthenticatedConnectionID == connectionID,
                let pipeline = sessionVideoPipeline, pipeline.context == sessionResources.context,
                pipeline.isActive
            else { return }

            NearaLog.network.warning("Frames dropped under load; waiting for a keyframe")
            pipeline.noteTransportDrop()

        case .message(let message, let connectionID):
            guard activeAuthenticatedConnectionID == connectionID else { return }

            handleTrustedMessage(message, connectionID: connectionID)

        case .terminated(let connectionID, let wasAuthenticated, let reason):
            NearaLog.network.info(
                "Client transport terminated: id=\(connectionID.uuidString, privacy: .public) authenticated=\(wasAuthenticated, privacy: .public) reason=\(String(describing: reason), privacy: .public)"
            )

            let hadLiveSession: Bool
            switch clientSessionState {
            case .authorized, .awaitingSessionReady: hadLiveSession = true
            default: hadLiveSession = false
            }

            let sessionFallbackName = hadLiveSession ? activePeerMacName : nil
            let flowMacName = activeConnectFlowName() ?? sessionFallbackName

            // Automatic Wired -> Wi-Fi fallback when a USB-C cable is unplugged
            // mid-session (or if the initial wired handshake fails).
            if isConnectedOverWired, let peerFingerprint = activePeerFingerprint,
                let macName = flowMacName
            {
                if case .unsupportedProtocolVersion = reason {
                    // Do not retry on protocol mismatch.
                } else if hadLiveSession || !wasAuthenticated {
                    NearaLog.network.info(
                        "Wired connection dropped; switching automatically to Wi-Fi")
                    stopTrustedConnection()
                    preferWiFiOnNextConnect = true
                    pendingConnectMacName = macName
                    pendingAutoSessionFingerprint = peerFingerprint
                    connectFlow = .connecting(name: macName)
                    connect(to: peerFingerprint)
                    return
                }
            }

            switch reason {
            case .endOfStream, .cancelled:
                let raw = "Your Mac closed the connection (\(reason))."
                stopTrustedConnection()
                if let flowMacName {
                    let issue: FriendlyIssue =
                        wasAuthenticated
                        ? .connectionLost(macName: flowMacName) : .unreachable(macName: flowMacName)
                    connectFlow = .failed(
                        name: flowMacName, status: FriendlyStatus.make(issue, raw: raw))
                }

            case .unsupportedProtocolVersion(let peer, let local):
                let message = NearaTransportError.versionMismatchMessage(
                    peerVersion: peer, localVersion: local, localRole: .client)

                abortTrustedConnection(
                    reason: message, isVersionMismatch: true,
                    issue: .versionMismatch(peer: peer, local: local),
                    fallbackFlowName: sessionFallbackName)

            default:
                let description =
                    wasAuthenticated
                    ? "Connection interrupted" : "Unable to establish secure connection"
                let issue: FriendlyIssue? = flowMacName.map { macName in
                    wasAuthenticated
                        ? .connectionLost(macName: macName) : .unreachable(macName: macName)
                }

                abortTrustedConnection(
                    reason: "\(description): \(reason)", issue: issue,
                    fallbackFlowName: sessionFallbackName)
            }
        }
    }

    // MARK: - Methods

    func stopTrustedConnection() {
        invalidateClientSession()

        reconnectAttemptID = nil

        reconnectTimer.cancel()

        discoveryFallbackTask?.cancel()
        discoveryFallbackTask = nil
        transportSwitchTask?.cancel()
        transportSwitchTask = nil
        pendingDiscoveryConnection = nil
        activeAddressSource = nil
        isConnectedOverWired = false

        expectedReconnectHandshake = nil
        activeAuthenticatedConnectionID = nil
        activePeerFingerprint = nil
        completedFinalization = nil
        peerBuildInfo = nil
        isVersionMismatchFailure = false

        pendingAutoSessionFingerprint = nil
        pendingConnectMacName = nil
        connectFlow = nil

        trustedConnectionState = .disconnected

        connection.disconnect()
        updateHostDiscoveryState()
    }

    func abortTrustedConnection(
        reason: String, isVersionMismatch: Bool = false, issue: FriendlyIssue? = nil,
        fallbackFlowName: String? = nil
    ) {
        let activeFlowName = activeConnectFlowName() ?? fallbackFlowName

        stopTrustedConnection()

        isVersionMismatchFailure = isVersionMismatch
        trustedConnectionState = .failed(reason)
        updateHostDiscoveryState()

        if let activeFlowName {
            let resolvedIssue = issue ?? .other(raw: reason)
            connectFlow = .failed(
                name: activeFlowName, status: FriendlyStatus.make(resolvedIssue, raw: reason))
        }

        NearaLog.network.error("Reconnection failed: \(reason, privacy: .public)")
    }

    func connect(to fingerprint: Data) {
        guard let device = trustedDeviceDirectory.device(fingerprint: fingerprint) else {
            abortTrustedConnection(reason: "Unknown trusted host")
            return
        }

        connectToTrustedDevice(device)
    }

    func resolvePendingDiscoveryConnectionIfPossible() {
        guard let pending = pendingDiscoveryConnection, reconnectAttemptID == pending.attemptID,
            trustedConnectionState == .connecting,
            let match = hostDiscovery.matchingHost(forFingerprint: pending.expectedHostFingerprint)
        else { return }

        pendingDiscoveryConnection = nil
        discoveryFallbackTask?.cancel()
        discoveryFallbackTask = nil

        openTrustedConnection(
            endpoint: match.endpoint, source: .localNetwork, attemptID: pending.attemptID,
            identity: pending.identity, expectedHostFingerprint: pending.expectedHostFingerprint,
            requiredInterface: match.wiredInterface)
    }

    func scheduleWiredUpgradeIfAvailable() {
        guard trustedConnectionState == .connected,
            case .authorized = clientSessionState,
            !isConnectedOverWired,
            transportSwitchTask == nil,
            let peerFingerprint = activePeerFingerprint,
            let macName = activePeerMacName,
            let match = hostDiscovery.matchingHost(forFingerprint: peerFingerprint),
            match.wiredInterface != nil
        else { return }

        transportSwitchTask = Task { @MainActor [weak self] in
            // Allow the newly attached USB-C link a brief moment to settle.
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }

            guard let self, !Task.isCancelled else { return }
            self.transportSwitchTask = nil

            guard self.trustedConnectionState == .connected,
                case .authorized = self.clientSessionState,
                !self.isConnectedOverWired,
                self.activePeerFingerprint == peerFingerprint,
                let currentMatch = self.hostDiscovery.matchingHost(forFingerprint: peerFingerprint),
                currentMatch.wiredInterface != nil
            else { return }

            NearaLog.network.info("USB-C wired interface detected; upgrading session to Wired")
            self.stopTrustedConnection()
            self.pendingConnectMacName = macName
            self.pendingAutoSessionFingerprint = peerFingerprint
            self.connectFlow = .connecting(name: macName)
            self.connect(to: peerFingerprint)
        }
    }
}
