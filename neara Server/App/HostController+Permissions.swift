//
//  HostController+Permissions.swift
//  neara Server
//
//  Created by Helloyunho on 12/5/26.
//

import Foundation
import os

extension HostController {
    // MARK: - Private Methods

    private func applyActiveCapabilities(
        _ newCapabilities: SessionCapabilities, oldCapabilities: SessionCapabilities,
        for peer: HostPeer, sessionID: UUID, requestID: UUID, outcome: PermissionChangeOutcome,
        savedGrant: SessionCapabilities
    ) throws {
        let connectionID = peer.connectionID

        // Stop audio sender before queuing permissionChangeResult
        // so no audio packets follow the capability removal.
        if oldCapabilities.contains(.audioStreaming) && !newCapabilities.contains(.audioStreaming),
            let session = peer.session, session.context.connectionID == connectionID,
            session.context.sessionID == sessionID
        {
            session.stopAudioImmediately()
        }

        if !newCapabilities.contains(.fileTransfer) {
            peer.fileReceiver.cancelAll()
            peer.fileSender?.close()
            peer.fileSender = nil
        }

        try peer.sessionAuthorizer.updateActiveCapabilities(newCapabilities, on: connectionID)

        try sendPermissionChangeResult(
            requestID: requestID, outcome: outcome, active: newCapabilities, savedGrant: savedGrant,
            for: peer, sessionID: sessionID)

        if oldCapabilities != newCapabilities {
            handleActiveCapabilitiesChanged(
                connectionID: connectionID, newCapabilities: newCapabilities)
        }
    }

    private func sendPermissionChangeResult(
        requestID: UUID, outcome: PermissionChangeOutcome, active: SessionCapabilities,
        savedGrant: SessionCapabilities, for peer: HostPeer, sessionID: UUID
    ) throws {
        let result = PermissionChangeResult(
            requestID: requestID, outcome: outcome, active: active, savedGrant: savedGrant)
        try result.validate()

        let payload = try result.serialize()
        let message = StreamMessage.control(.permissionChangeResult, payload: payload)
        try sendSessionMessage(message, connectionID: peer.connectionID, sessionID: sessionID)
    }

    @discardableResult private func startPermissionChangeApprovalTimeout(
        requestID: UUID, for peer: HostPeer, sessionID: UUID
    ) -> ContinuousClock.Instant {
        let connectionID = peer.connectionID

        return peer.permissionChangeApprovalTimer.arm(duration: .seconds(60)) {
            [weak self, weak peer] in
            guard let self, let peer, self.peers[connectionID] === peer,
                let pending = peer.pendingPermissionChange, pending.connectionID == connectionID,
                pending.sessionID == sessionID, pending.request.requestID == requestID
            else { return }

            self.resolveApproval(id: requestID, connectionID: connectionID, answer: .timedOut)
        }
    }

    // MARK: - Methods

    func persistSavedGrant(_ newSavedGrant: SessionCapabilities, for device: TrustedDevice) throws
        -> TrustedDevice
    {
        try newSavedGrant.validate()

        let fingerprint = try localFingerprint()

        var updated = device
        updated.savedGrant = newSavedGrant

        try TrustedDeviceStore.save(updated, localRole: .host, localFingerprint: fingerprint)

        try trustedDeviceDirectory.upsert(updated)
        peer(forFingerprint: updated.fingerprint)?.device = updated

        return updated
    }

    func updateSavedGrant(_ newSavedGrant: SessionCapabilities, for fingerprint: Data) {
        guard let device = trustedDeviceDirectory.device(fingerprint: fingerprint) else { return }

        let sanitized = newSavedGrant.union([.videoStreaming])

        guard sanitized != device.savedGrant else { return }

        let updated: TrustedDevice
        do {
            // Revoking the permission also revokes the enrolled key, so
            // granting it again starts from a fresh biometric enrollment.
            var next = device
            if device.savedGrant.contains(.macUnlock) && !sanitized.contains(.macUnlock) {
                next.unlockPublicKey = nil
            }

            updated = try persistSavedGrant(sanitized, for: next)
        } catch {
            NearaLog.session.error(
                "Failed to update saved grant: \(String(describing: error), privacy: .public)")
            return
        }

        guard trustOperationsAvailable, let peer = peer(forFingerprint: fingerprint),
            peer.isVerified,
            case .authorized(let authorizedConnectionID, let grant) = peer.sessionAuthorizer.state,
            authorizedConnectionID == peer.connectionID
        else { return }

        let oldCapabilities = grant.grantedCapabilities
        let newActive = oldCapabilities.intersection(updated.savedGrant).union([.videoStreaming])

        guard newActive != oldCapabilities else { return }

        do {
            try applyActiveCapabilities(
                newActive, oldCapabilities: oldCapabilities, for: peer, sessionID: grant.sessionID,
                requestID: UUID(), outcome: .applied, savedGrant: updated.savedGrant)

            NearaLog.session.info(
                "Active capabilities lowered by host settings for \(peer.device.card.deviceName): \(newActive.rawValue, privacy: .public)"
            )
        } catch {
            disconnectPeer(
                connectionID: peer.connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    func receivePermissionChangeRequest(_ payload: Data, for peer: HostPeer) throws {
        let connectionID = peer.connectionID

        guard peers[connectionID] === peer, peer.isVerified,
            case .authorized(let authorizedConnectionID, let grant) = peer.sessionAuthorizer.state,
            authorizedConnectionID == connectionID,
            let device = trustedDeviceDirectory.device(fingerprint: peer.fingerprint)
        else { throw SessionAuthorizationError.invalidState }

        peer.device = device

        let request = try PermissionChangeRequest.deserialize(payload)

        guard !peer.seenPermissionChangeRequestIDs.contains(request.requestID) else {
            throw SessionAuthorizationError.replayedRequest
        }

        guard peer.seenPermissionChangeRequestIDs.count < 4096 else {
            throw SessionAuthorizationError.requestLimitExceeded
        }

        peer.seenPermissionChangeRequestIDs.insert(request.requestID)

        if let existing = peer.pendingPermissionChange {
            denyPermissionChange(
                requestID: existing.request.requestID, connectionID: existing.connectionID,
                outcome: .denied)

            guard peers[connectionID] === peer, case .authorized = peer.sessionAuthorizer.state
            else { return }
        }

        let decision = try PermissionCeiling.decide(
            requested: request.requested, savedGrant: device.savedGrant)

        switch decision {
        case .apply(let requestedCaps):
            let oldCapabilities = grant.grantedCapabilities

            try applyActiveCapabilities(
                requestedCaps, oldCapabilities: oldCapabilities, for: peer,
                sessionID: grant.sessionID, requestID: request.requestID, outcome: .applied,
                savedGrant: device.savedGrant)

            NearaLog.session.info(
                "Permission change applied: \(requestedCaps.rawValue, privacy: .public)")

        case .needsApproval(let requested, let extra):
            let base = requested.intersection(device.savedGrant).union([.videoStreaming])

            peer.pendingPermissionChange = HostPeer.PendingPermissionChange(
                connectionID: connectionID, sessionID: grant.sessionID, request: request,
                baseCapabilities: base, extraCapabilities: extra)

            let deadline = startPermissionChangeApprovalTimeout(
                requestID: request.requestID, for: peer, sessionID: grant.sessionID)

            let approval = PendingApproval(
                id: request.requestID, connectionID: connectionID,
                deviceName: device.card.deviceName, kind: .permissionChange, extra: extra,
                deadline: deadline)
            approvalLedger.add(approval)
            permissionPromptNotifier.post(approval)

            NearaLog.session.info(
                "Permission change awaiting approval for extra: \(extra.rawValue, privacy: .public)"
            )
        }
    }

    func performApprovePermissionChange(
        requestID: UUID, for peer: HostPeer, capabilities: SessionCapabilities
    ) {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified,
            let pending = peer.pendingPermissionChange, pending.connectionID == connectionID,
            pending.request.requestID == requestID,
            case .authorized(let authorizedConnectionID, let grant) = peer.sessionAuthorizer.state,
            authorizedConnectionID == connectionID, grant.sessionID == pending.sessionID,
            let device = trustedDeviceDirectory.device(fingerprint: peer.fingerprint)
        else { return }

        guard peer.permissionChangeApprovalTimer.isBeforeDeadline else {
            performDenyPermissionChange(requestID: requestID, for: peer, outcome: .timedOut)
            return
        }

        guard capabilities.isSubset(of: pending.request.requested) else { return }

        let oldCapabilities = grant.grantedCapabilities

        do {
            try capabilities.validate()

            let updatedSavedGrant = PermissionCeiling.approve(
                requested: capabilities, savedGrant: device.savedGrant)

            let effectiveSavedGrant: SessionCapabilities
            if updatedSavedGrant != device.savedGrant {
                let updatedDevice = try persistSavedGrant(updatedSavedGrant, for: device)
                effectiveSavedGrant = updatedDevice.savedGrant
                NearaLog.session.info(
                    "Saved grant raised: \(effectiveSavedGrant.rawValue, privacy: .public)")
            } else {
                effectiveSavedGrant = device.savedGrant
            }

            clearPendingPermissionChange(for: peer)

            try applyActiveCapabilities(
                capabilities, oldCapabilities: oldCapabilities, for: peer,
                sessionID: grant.sessionID, requestID: requestID, outcome: .approved,
                savedGrant: effectiveSavedGrant)

            NearaLog.session.info(
                "Permission change approved: \(capabilities.rawValue, privacy: .public)")

        } catch {
            disconnectPeer(connectionID: connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    func denyPermissionChange(
        requestID: UUID, connectionID: UUID, outcome: PermissionChangeOutcome = .denied
    ) {
        guard peer(for: connectionID) != nil else { return }

        resolveApproval(
            id: requestID, connectionID: connectionID,
            answer: outcome == .timedOut ? .timedOut : .deny)
    }

    func performDenyPermissionChange(
        requestID: UUID, for peer: HostPeer, outcome: PermissionChangeOutcome = .denied
    ) {
        let connectionID = peer.connectionID

        guard trustOperationsAvailable, peers[connectionID] === peer, peer.isVerified,
            let pending = peer.pendingPermissionChange, pending.connectionID == connectionID,
            pending.request.requestID == requestID,
            case .authorized(let authorizedConnectionID, let grant) = peer.sessionAuthorizer.state,
            authorizedConnectionID == connectionID, grant.sessionID == pending.sessionID,
            let device = trustedDeviceDirectory.device(fingerprint: peer.fingerprint)
        else { return }

        let effectiveOutcome: PermissionChangeOutcome
        if peer.permissionChangeApprovalTimer.isBeforeDeadline {
            effectiveOutcome = outcome
        } else {
            effectiveOutcome = .timedOut
        }

        clearPendingPermissionChange(for: peer)

        do {
            try sendPermissionChangeResult(
                requestID: requestID, outcome: effectiveOutcome, active: grant.grantedCapabilities,
                savedGrant: device.savedGrant, for: peer, sessionID: grant.sessionID)

            NearaLog.session.info(
                "Permission change \(effectiveOutcome.rawValue, privacy: .public)")

        } catch {
            disconnectPeer(connectionID: connectionID, closeTransport: true, reason: .cancelled)
        }
    }

    func clearPendingPermissionChange(for peer: HostPeer) {
        peer.permissionChangeApprovalTimer.cancel()
        if let existing = peer.pendingPermissionChange {
            _ = approvalLedger.resolve(
                id: existing.request.requestID, connectionID: peer.connectionID, .deny)
            permissionPromptNotifier.remove(id: existing.request.requestID)
        }
        peer.pendingPermissionChange = nil
    }

    func handleActiveCapabilitiesChanged(connectionID: UUID, newCapabilities: SessionCapabilities) {
        guard let peer = peer(for: connectionID), let session = peer.session,
            session.context.connectionID == connectionID
        else { return }

        Task { @MainActor in await session.apply(capabilities: newCapabilities) }

        sendMacUnlockStatus(to: peer)
    }
}
