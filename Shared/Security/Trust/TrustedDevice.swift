//
//  TrustedDevice.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

enum TrustedDeviceError: Error {
    case unsupportedVersion
    case invalidPeerRole
    case localIdentityMismatch
    case invalidFingerprint
    case invalidPairingDate
    case invalidRecord
    case recordTooLarge
    case keychainFailure(OSStatus)
}

struct ManualEndpoint: Codable, Equatable, Sendable {
    let host: String
    let port: UInt16
}

struct DevicePreferences: Codable, Equatable, Sendable {
    static let `default` = DevicePreferences(
        displayScale: .retina1x, frameRate: .fps60, bitrate: .auto, audioEnabled: true,
        showTouchCursor: false)

    var displayScale: DisplayScale
    var frameRate: FrameRatePreference
    var bitrate: BitratePreference
    var audioEnabled: Bool
    var showTouchCursor: Bool

    /// Takes effect the next time a session starts.
    var displaySource: DisplaySource = .extended

    /// The screen to mirror; the main one when nil.
    var mirrorDisplayID: UInt32?

    /// Stream in HDR when both the Mac screen and this device support it.
    var hdrEnabled: Bool = true

    /// Dim the mirrored Mac display while streaming for privacy.
    var dimMirroredDisplay: Bool = false
}

extension DevicePreferences {
    // Saved before newer fields existed, so they may be missing.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        displayScale = try container.decode(DisplayScale.self, forKey: .displayScale)
        frameRate = try container.decode(FrameRatePreference.self, forKey: .frameRate)
        bitrate = try container.decode(BitratePreference.self, forKey: .bitrate)
        audioEnabled = try container.decode(Bool.self, forKey: .audioEnabled)
        showTouchCursor = try container.decode(Bool.self, forKey: .showTouchCursor)
        displaySource =
            try container.decodeIfPresent(DisplaySource.self, forKey: .displaySource) ?? .extended
        mirrorDisplayID = try container.decodeIfPresent(UInt32.self, forKey: .mirrorDisplayID)
        hdrEnabled = try container.decodeIfPresent(Bool.self, forKey: .hdrEnabled) ?? true
        dimMirroredDisplay =
            try container.decodeIfPresent(Bool.self, forKey: .dimMirroredDisplay) ?? false
    }
}

struct TrustedDevice: Codable, Equatable, Sendable {
    static let currentVersion: UInt8 = 2

    let version: UInt8
    let card: PairingCard
    let localCertificateFingerprint: Data
    let pairingRequestID: UUID
    let pairedAt: Date

    var savedGrant: SessionCapabilities
    var manualEndpoint: ManualEndpoint?
    var preferences: DevicePreferences

    /// X9.63 public key of the device's Secure Enclave unlock key. Only
    /// the Mac stores it, and only once the device has enrolled.
    var unlockPublicKey: Data?

    init(
        version: UInt8 = Self.currentVersion, card: PairingCard, localCertificateFingerprint: Data,
        pairingRequestID: UUID, pairedAt: Date, savedGrant: SessionCapabilities,
        manualEndpoint: ManualEndpoint? = nil, preferences: DevicePreferences = .default,
        unlockPublicKey: Data? = nil
    ) {
        self.version = version
        self.card = card
        self.localCertificateFingerprint = localCertificateFingerprint
        self.pairingRequestID = pairingRequestID
        self.pairedAt = pairedAt
        self.savedGrant = savedGrant
        self.manualEndpoint = manualEndpoint
        self.preferences = preferences
        self.unlockPublicKey = unlockPublicKey
    }
}

extension TrustedDevice {
    var fingerprint: Data { card.certificateFingerprint }

    func validate(localRole: DeviceRole, localFingerprint: Data) throws {
        guard version == Self.currentVersion else { throw TrustedDeviceError.unsupportedVersion }

        try card.validate()

        guard card.role != localRole else { throw TrustedDeviceError.invalidPeerRole }

        guard localCertificateFingerprint.count == 32, localFingerprint.count == 32,
            card.certificateFingerprint.count == 32
        else { throw TrustedDeviceError.invalidFingerprint }

        guard localCertificateFingerprint == localFingerprint else {
            throw TrustedDeviceError.localIdentityMismatch
        }

        guard card.certificateFingerprint != localFingerprint else {
            throw TrustedDeviceError.invalidFingerprint
        }

        guard pairedAt.timeIntervalSince1970.isFinite else {
            throw TrustedDeviceError.invalidPairingDate
        }

        if let manualEndpoint {
            guard !manualEndpoint.host.isEmpty, manualEndpoint.host.utf8.count <= 255,
                !manualEndpoint.host.contains(where: { $0.isWhitespace || $0.isNewline }),
                manualEndpoint.port != 0
            else { throw TrustedDeviceError.invalidRecord }
        }

        try savedGrant.validate()

        if let unlockPublicKey {
            guard MacUnlockSignature.isValidPublicKey(unlockPublicKey) else {
                throw TrustedDeviceError.invalidRecord
            }
        }
    }
}
