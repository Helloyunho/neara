//
//  HostController+Identity.swift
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

// MARK: - Identity

extension HostController {
    // MARK: - Private Methods

    private static func isKeychainLockedError(_ error: Error) -> Bool {
        if case IdentityContinuityError.keychainFailure(errSecInteractionNotAllowed) = error {
            return true
        }

        if case TrustedDeviceError.keychainFailure(errSecInteractionNotAllowed) = error {
            return true
        }

        return (error as NSError).code == Int(errSecInteractionNotAllowed)
    }

    private func observeScreenUnlockForIdentityRetry() {
        guard unlockIdentityRetryObserver == nil else { return }

        NearaLog.security.warning("Keychain locked; will retry automatically on unlock")

        unlockIdentityRetryObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }

                self.stopUnlockIdentityRetryObserver()
                NearaLog.security.info("Screen unlocked; retrying initialization")
                self.retryIdentity()
            }
        }
    }

    private func stopUnlockIdentityRetryObserver() {
        if let observer = unlockIdentityRetryObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            unlockIdentityRetryObserver = nil
        }
    }

    // MARK: - Methods

    func initializeIdentity() {
        guard identityState == .idle else { return }

        identityState = .initializing

        do {
            let identity = try DeviceIdentityStore.loadOrCreate(role: .host)

            localIdentity = identity

            let card = try PairingCardFactory.make(
                identity: identity, deviceName: HostLocalNames.computerName(), role: .host,
                host: HostLocalNames.localNetworkHost(), port: ManualMac.defaultPort)
            localCard = card

            let fingerprint = try localFingerprint()

            let directory = try TrustedDeviceStore.loadDirectory(
                localRole: .host, localFingerprint: fingerprint)

            trustedDeviceDirectory = directory
            syncAllowedClientFingerprints()

            if let latestDevice = latestTrustedDevice {
                NearaLog.security.info("Remembered device: \(latestDevice.card.deviceName)")
            } else {
                NearaLog.security.info("No trusted device")
            }

            identityState = .ready
            stopUnlockIdentityRetryObserver()
            startDoorbellListener()

            NearaLog.security.info("Native host identity ready")

        } catch {
            stopDoorbellListener()
            localIdentity = nil
            localCard = nil
            trustedDeviceDirectory = TrustedDeviceDirectory()
            syncAllowedClientFingerprints()

            identityState = .failed(error.localizedDescription)

            NearaLog.security.error(
                "Initialization failed: \(String(describing: error), privacy: .public)")

            if Self.isKeychainLockedError(error) { observeScreenUnlockForIdentityRetry() }
        }
    }

    func localFingerprint() throws -> Data {
        guard let localIdentity else { throw TrustedDeviceError.invalidRecord }

        let certificate = try DeviceIdentityStore.certificate(from: localIdentity)

        return TLSConfiguration.fingerprint(of: certificate)
    }

    func retryIdentity() {
        guard case .failed = identityState else { return }

        identityState = .idle
        initializeIdentity()
        ensureListening()
    }
}
