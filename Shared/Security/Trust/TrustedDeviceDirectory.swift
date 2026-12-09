//
//  TrustedDeviceDirectory.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

struct TrustedDeviceDirectory: Equatable, Sendable {
    // MARK: - Private Methods

    private static func sorted(_ devices: [TrustedDevice]) -> [TrustedDevice] {
        devices.sorted { lhs, rhs in
            if lhs.pairedAt != rhs.pairedAt { return lhs.pairedAt < rhs.pairedAt }

            return lhs.fingerprint.lexicographicallyPrecedes(rhs.fingerprint)
        }
    }

    // MARK: - Properties

    static let maximumDevices = 32
    private(set) var devices: [TrustedDevice]

    // MARK: - Initialization

    init(devices: [TrustedDevice] = []) { self.devices = Self.sorted(devices) }

    // MARK: - Methods

    func device(fingerprint: Data) -> TrustedDevice? {
        devices.first { $0.fingerprint == fingerprint }
    }

    mutating func upsert(_ device: TrustedDevice) throws {
        if let index = devices.firstIndex(where: { $0.fingerprint == device.fingerprint }) {
            devices[index] = device
        } else {
            guard devices.count < Self.maximumDevices else {
                throw TrustedDeviceError.recordTooLarge
            }
            devices.append(device)
        }
        devices = Self.sorted(devices)
    }

    mutating func remove(fingerprint: Data) { devices.removeAll { $0.fingerprint == fingerprint } }

    mutating func updateSavedGrant(_ grant: SessionCapabilities, fingerprint: Data) throws {
        try grant.validate()

        guard let index = devices.firstIndex(where: { $0.fingerprint == fingerprint }) else {
            return
        }

        devices[index].savedGrant = grant
    }

    mutating func updatePreferences(_ preferences: DevicePreferences, fingerprint: Data) {
        guard let index = devices.firstIndex(where: { $0.fingerprint == fingerprint }) else {
            return
        }

        devices[index].preferences = preferences
    }
}
