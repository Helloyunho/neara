//
//  ClientController+Trust.swift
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

// MARK: - Persistent trust

extension ClientController {
    func retryPendingTrustRemoval() {
        guard let fingerprint = pendingRemovalFingerprint else { return }

        forgetTrustedDevice(fingerprint: fingerprint)
    }

    func forgetTrustedDevice(fingerprint: Data) {
        guard !isRemovingTrust else { return }

        isRemovingTrust = true
        trustRemovalError = nil

        defer { isRemovingTrust = false }

        // Disconnect only if connected or connecting to the targeted host.
        if activePeerFingerprint == fingerprint
            || expectedReconnectHandshake?.hostFingerprint == fingerprint
            || pendingDiscoveryConnection?.expectedHostFingerprint == fingerprint
        {
            stopTrustedConnection()
        }

        if provisionalHost?.certificateFingerprint == fingerprint
            || pendingInvitation?.hostCard.certificateFingerprint == fingerprint
        {
            abortClientPairing()
        }

        if completedFinalization?.hostFingerprint == fingerprint { completedFinalization = nil }

        // Immediately revoke in-memory trust for the targeted host only.
        pendingRemovalFingerprint = fingerprint
        trustedDeviceDirectory.remove(fingerprint: fingerprint)
        peerSavedGrant = latestTrustedDevice?.savedGrant ?? []

        do {
            try TrustedDeviceStore.remove(fingerprint: fingerprint, localRole: .client)

            pendingRemovalFingerprint = nil

            if trustedDeviceDirectory.devices.isEmpty {
                pairingStatus = ""
                pairingFriendlyStatus = nil
            }

            NearaLog.security.info("Trusted host forgotten")

        } catch {
            trustRemovalError = String(describing: error)

            NearaLog.security.error(
                "Device removal failed: \(String(describing: error), privacy: .public)")
        }
    }
}
