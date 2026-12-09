//
//  ClientController+Identity.swift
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

// MARK: - Identity

extension ClientController {
    func initializeIdentity() {
        guard identityState == .idle else { return }

        identityState = .initializing

        do {
            let identity = try DeviceIdentityStore.loadOrCreate(role: .client)
            localIdentity = identity

            let fingerprint = try localFingerprint()
            localCard = try PairingCardFactory.make(
                identity: identity,
                deviceName: ClientDeviceName.stored()
                    ?? ClientDeviceName.defaultName(fingerprint: fingerprint), role: .client)

            let directory = try TrustedDeviceStore.loadDirectory(
                localRole: .client, localFingerprint: fingerprint)

            trustedDeviceDirectory = directory

            let trustedDevice = latestTrustedDevice
            peerSavedGrant = trustedDevice?.savedGrant ?? []

            if let trustedDevice {
                NearaLog.security.info("Remembered device: \(trustedDevice.card.deviceName)")
            } else {
                NearaLog.security.info("No trusted device")
            }

            identityState = .ready

            NearaLog.security.info("Native client identity ready")

        } catch {
            localIdentity = nil
            localCard = nil
            trustedDeviceDirectory = TrustedDeviceDirectory()
            peerSavedGrant = []

            identityState = .failed(error.localizedDescription)

            NearaLog.security.error(
                "Initialization failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Renames this iPad. Macs see the new name the next time they pair
    /// with it. An empty name goes back to the default.
    func setDeviceName(_ name: String) {
        ClientDeviceName.store(name)

        guard let localIdentity, let fingerprint = try? localFingerprint() else { return }

        do {
            localCard = try PairingCardFactory.make(
                identity: localIdentity,
                deviceName: ClientDeviceName.stored()
                    ?? ClientDeviceName.defaultName(fingerprint: fingerprint), role: .client)
        } catch {
            NearaLog.security.error("Rename failed: \(String(describing: error), privacy: .public)")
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
    }
}
