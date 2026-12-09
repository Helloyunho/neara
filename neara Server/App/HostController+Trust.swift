//
//  HostController+Trust.swift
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

// MARK: - Persistent trust

extension HostController {
    func retryPendingTrustRemoval() {
        guard let fingerprint = pendingRemovalFingerprint else { return }

        forgetTrustedDevice(fingerprint: fingerprint)
    }

    func forgetTrustedDevice(fingerprint: Data) {
        guard !isRemovingTrust else { return }

        isRemovingTrust = true
        trustRemovalError = nil

        defer {
            isRemovingTrust = false
            if trustOperationsAvailable { ensureListening() }
        }

        // Disconnect only the targeted device, leaving all other peers running.
        let matchingConnectionIDs = peers.values.filter { $0.fingerprint == fingerprint }.map(
            \.connectionID)

        for connectionID in matchingConnectionIDs {
            disconnectPeer(connectionID: connectionID, closeTransport: true, reason: .cancelled)
        }

        if provisionalPeer?.certificateFingerprint == fingerprint { abortProvisionalPairing() }

        if completedFinalization?.clientFingerprint == fingerprint { completedFinalization = nil }

        // Immediately revoke in-memory trust for the targeted device only.
        pendingRemovalFingerprint = fingerprint
        trustedDeviceDirectory.remove(fingerprint: fingerprint)
        syncAllowedClientFingerprints()
        unlockAuthorizers[fingerprint] = nil

        do {
            try TrustedDeviceStore.remove(fingerprint: fingerprint, localRole: .host)

            pendingRemovalFingerprint = nil

            NearaLog.security.info("Trusted device forgotten")
        } catch {
            trustRemovalError = String(describing: error)

            NearaLog.security.error(
                "Device removal failed: \(String(describing: error), privacy: .public)")
        }
    }
}
