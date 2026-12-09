//
//  HostController+Unlock.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import os

extension HostController {
    // MARK: - Private Methods

    private func authorizedUnlockContext(for peer: HostPeer) throws -> (
        grant: SessionGrant, device: TrustedDevice
    ) {
        guard trustOperationsAvailable, peers[peer.connectionID] === peer, peer.isVerified,
            let grant = peer.activeGrant,
            let device = trustedDeviceDirectory.device(fingerprint: peer.fingerprint)
        else { throw SessionAuthorizationError.invalidState }

        return (grant, device)
    }

    private func isUnlockAllowed(for device: TrustedDevice) -> Bool {
        macUnlock.isPasswordStored && device.savedGrant.contains(.macUnlock)
    }

    private func sendMacUnlockResult(
        _ outcome: MacUnlockOutcome, requestID: UUID, to peer: HostPeer, sessionID: UUID
    ) {
        do {
            let result = MacUnlockResult(requestID: requestID, outcome: outcome)
            let message = StreamMessage.control(.macUnlockResult, payload: try result.serialize())

            try sendSessionMessage(message, connectionID: peer.connectionID, sessionID: sessionID)

            NearaLog.session.info("Mac unlock result: \(outcome.rawValue, privacy: .public)")
        } catch {
            NearaLog.session.warning("Mac unlock result could not be sent")
        }
    }

    private func persistUnlockPublicKey(_ key: Data?, for device: TrustedDevice) throws {
        var updated = device
        updated.unlockPublicKey = key

        try TrustedDeviceStore.save(updated, localRole: .host, localFingerprint: localFingerprint())
        try trustedDeviceDirectory.upsert(updated)

        peer(forFingerprint: updated.fingerprint)?.device = updated
    }

    // MARK: - Methods

    /// Tells the iPad whether the Mac is locked and whether it may be
    /// unlocked. Sent only while the iPad's session holds `.macUnlock`.
    func sendMacUnlockStatus(to peer: HostPeer) {
        guard let (grant, device) = try? authorizedUnlockContext(for: peer),
            grant.grantedCapabilities.contains(.macUnlock)
        else { return }

        let status = MacUnlockStatus(
            isLocked: macUnlock.isLocked, isAvailable: isUnlockAllowed(for: device),
            isEnrolled: device.unlockPublicKey != nil)

        do {
            let message = StreamMessage.control(.macUnlockStatus, payload: try status.serialize())

            try sendSessionMessage(message, connectionID: peer.connectionID, sessionID: grant.sessionID)
        } catch { NearaLog.session.warning("Mac unlock status could not be sent") }
    }

    func broadcastMacUnlockStatus() {
        for peer in activeSessionPeers { sendMacUnlockStatus(to: peer) }
    }

    func beginMacUnlockSession(for peer: HostPeer) {
        unlockAuthorizers[peer.fingerprint, default: MacUnlockAuthorizer()].beginSession()
    }

    /// Forgets the enrolled iPad key, so the iPad enrolls a new one with
    /// its next biometric-confirmed unlock.
    func resetUnlockKey(fingerprint: Data) {
        guard let device = trustedDeviceDirectory.device(fingerprint: fingerprint),
            device.unlockPublicKey != nil
        else { return }

        do { try persistUnlockPublicKey(nil, for: device) } catch {
            NearaLog.session.error("Unlock key could not be reset")
            return
        }

        if let peer = peer(forFingerprint: fingerprint) { sendMacUnlockStatus(to: peer) }
    }

    func receiveMacUnlockChallengeRequest(_ payload: Data, for peer: HostPeer) throws {
        let (grant, device) = try authorizedUnlockContext(for: peer)
        let request = try MacUnlockChallengeRequest.deserialize(payload)

        let refusal: MacUnlockOutcome? =
            !isUnlockAllowed(for: device) ? .notAllowed : (macUnlock.isLocked ? nil : .notLocked)

        let decision = try unlockAuthorizers[peer.fingerprint, default: MacUnlockAuthorizer()]
            .issueChallenge(for: request, refusal: refusal)

        switch decision {
        case .issued(let challenge):
            let message = StreamMessage.control(.macUnlockChallenge, payload: try challenge.serialize())

            try sendSessionMessage(message, connectionID: peer.connectionID, sessionID: grant.sessionID)

        case .rejected(let outcome):
            sendMacUnlockResult(
                outcome, requestID: request.requestID, to: peer, sessionID: grant.sessionID)
        }
    }

    func receiveMacUnlockProof(_ payload: Data, for peer: HostPeer) async throws {
        let (grant, device) = try authorizedUnlockContext(for: peer)
        let proof = try MacUnlockProof.deserialize(payload)

        let verdict = try unlockAuthorizers[peer.fingerprint, default: MacUnlockAuthorizer()]
            .verify(
                proof, sessionID: grant.sessionID, clientFingerprint: peer.fingerprint,
                hostFingerprint: localFingerprint(), enrolledPublicKey: device.unlockPublicKey)

        func reply(_ outcome: MacUnlockOutcome) {
            sendMacUnlockResult(
                outcome, requestID: proof.requestID, to: peer, sessionID: grant.sessionID)
        }

        guard case .accepted(let newPublicKey) = verdict else {
            if case .rejected(let outcome) = verdict { reply(outcome) }
            return
        }

        // Re-check now: the Mac user may have changed settings while the
        // iPad was waiting on Face ID.
        guard isUnlockAllowed(for: device) else { return reply(.notAllowed) }
        guard macUnlock.isLocked else { return reply(.notLocked) }

        if let newPublicKey {
            do { try persistUnlockPublicKey(newPublicKey, for: device) } catch {
                NearaLog.session.error("Unlock key could not be stored")
                return reply(.notAllowed)
            }
        }

        let outcome = await macUnlock.unlock()

        reply(outcome)
        sendMacUnlockStatus(to: peer)
    }
}
