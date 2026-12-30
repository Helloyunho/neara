//
//  HostController+SessionTermination.swift
//  neara Server
//
//  Created by Helloyunho on 12/5/26.
//

import Foundation
import os

extension HostController {
    // MARK: - Private Methods

    private func sendTerminationMessage(
        _ termination: SessionEnd, type: MessageType, for peer: HostPeer
    ) throws {
        let connectionID = peer.connectionID

        guard type == .sessionEnd || type == .sessionEndAck else {
            throw SessionAuthorizationError.invalidMessage
        }

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified else {
            throw SessionAuthorizationError.invalidState
        }

        let payload = try termination.serialize()
        let message = StreamMessage.control(type, payload: payload)

        server.send(message.serialize(), on: connectionID)
    }

    private func startSessionTerminationTimeout(termination: SessionEnd, for peer: HostPeer) {
        let connectionID = peer.connectionID

        peer.sessionTerminationTimer.arm(duration: .seconds(5)) { [weak self, weak peer] in
            guard let self, let peer, self.peers[connectionID] === peer,
                case .terminating(let expectedConnectionID, _, let expectedTermination) = peer
                    .sessionAuthorizer.state, expectedConnectionID == connectionID,
                expectedTermination == termination
            else { return }

            NearaLog.session.warning("Termination timed out for \(peer.device.card.deviceName)")
            self.disconnectPeer(
                connectionID: connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    private func deactivateSessionResources(for peer: HostPeer, sessionID: UUID) {
        clearPendingPermissionChange(for: peer)
        peer.seenPermissionChangeRequestIDs.removeAll()
        peer.clearPendingDisplayConfiguration()

        let context = SessionContext(connectionID: peer.connectionID, sessionID: sessionID)

        server.revokeSession(context)
        peer.fileReceiver.cancelAll()
        peer.fileSender?.close()
        peer.fileSender = nil
        endPeerSession(peer)
        peer.sessionResources.end(context)

        NearaLog.session.info("Fence: session revoked")
    }

    // MARK: - Methods

    func endPeerSession(_ peer: HostPeer) {
        guard let session = peer.session else { return }

        peer.session = nil

        let fingerprint = peer.fingerprint
        let endID = UUID()
        let previousEndTask = pendingSessionEndTasks[fingerprint]

        let task = Task { @MainActor [weak self] in
            await previousEndTask?.value
            await session.end()

            if let self, self.pendingSessionEndTaskIDs[fingerprint] == endID {
                self.pendingSessionEndTasks.removeValue(forKey: fingerprint)
                self.pendingSessionEndTaskIDs.removeValue(forKey: fingerprint)
            }
        }

        pendingSessionEndTaskIDs[fingerprint] = endID
        pendingSessionEndTasks[fingerprint] = task
    }

    func invalidatePeerAuthorization(_ peer: HostPeer) {
        let connectionID = peer.connectionID

        for approval in approvalLedger.removeAll(for: connectionID) {
            permissionPromptNotifier.remove(id: approval.id)
        }

        switch peer.sessionAuthorizer.state {
        case .authorized(let authorizedConnectionID, let grant)
        where authorizedConnectionID == connectionID:
            server.revokeSession(
                SessionContext(connectionID: connectionID, sessionID: grant.sessionID))

        case .terminating(let terminatingConnectionID, let grant, _)
        where terminatingConnectionID == connectionID:
            server.revokeSession(
                SessionContext(connectionID: connectionID, sessionID: grant.sessionID))

        default: break
        }

        peer.sessionAuthorizer.invalidate()
        peer.fileReceiver.cancelAll()
        peer.fileSender?.close()
        peer.fileSender = nil
        endPeerSession(peer)
        peer.sessionResources.endAll()

        peer.pendingSessionBaseCapabilities = nil
        peer.pendingSessionExtraCapabilities = nil
        clearPendingPermissionChange(for: peer)
        peer.seenPermissionChangeRequestIDs.removeAll()
        peer.clearPendingDisplayConfiguration()
        peer.clearAllTimeouts()

        NearaLog.session.info("Authorization invalidated for \(peer.device.card.deviceName)")
    }

    func invalidateAllPeerAuthorizations() {
        let existingPeers = Array(peers.values)
        peers.removeAll()
        peerRouter.removeAll()

        for peer in existingPeers { invalidatePeerAuthorization(peer) }

        server.revokeAllSessions()

        for approval in approvalLedger.removeAll() {
            permissionPromptNotifier.remove(id: approval.id)
        }
    }

    func endAuthorizedSession(connectionID: UUID) {
        guard trustOperationsAvailable, let peer = peer(for: connectionID), peer.isVerified,
            case .authorized = peer.sessionAuthorizer.state
        else { return }

        do {
            let termination = try peer.sessionAuthorizer.beginTermination(on: connectionID)
            deactivateSessionResources(for: peer, sessionID: termination.sessionID)

            startSessionTerminationTimeout(termination: termination, for: peer)

            try sendTerminationMessage(termination, type: .sessionEnd, for: peer)

            NearaLog.session.info(
                "Local permissions revoked for \(peer.device.card.deviceName); waiting for termination acknowledgment"
            )

        } catch {
            disconnectPeer(connectionID: connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    func receiveSessionEnd(_ payload: Data, for peer: HostPeer) throws {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified else {
            throw SessionAuthorizationError.invalidState
        }

        let termination = try SessionEnd.deserialize(payload)

        let simultaneous: Bool
        if case .terminating = peer.sessionAuthorizer.state {
            simultaneous = true
        } else {
            simultaneous = false
        }
        if simultaneous {
            guard peer.sessionTerminationTimer.isBeforeDeadline else {
                throw SessionAuthorizationError.timeout
            }
        }

        try peer.sessionAuthorizer.acceptRemoteTermination(termination, on: connectionID)

        deactivateSessionResources(for: peer, sessionID: termination.sessionID)

        try sendTerminationMessage(termination, type: .sessionEndAck, for: peer)

        if simultaneous {
            NearaLog.session.info("Simultaneous termination acknowledged")
        } else {
            NearaLog.session.info("Client ended session; returned to idle")
        }
    }

    func receiveSessionEndAck(_ payload: Data, for peer: HostPeer) throws {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified else {
            throw SessionAuthorizationError.invalidState
        }

        guard peer.sessionTerminationTimer.isBeforeDeadline else {
            throw SessionAuthorizationError.timeout
        }

        let acknowledgment = try SessionEnd.deserialize(payload)

        try peer.sessionAuthorizer.finishTermination(acknowledgment, on: connectionID)

        peer.sessionTerminationTimer.cancel()

        NearaLog.session.info("Termination acknowledged")
    }
}
