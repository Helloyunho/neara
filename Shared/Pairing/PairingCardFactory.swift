//
//  PairingCardFactory.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation
import Security

enum PairingCardFactory {
    static func make(
        identity: SecIdentity, deviceName: String, role: DeviceRole, host: String? = nil,
        port: UInt16? = nil
    ) throws -> PairingCard {
        let certificate = try DeviceIdentityStore.certificate(from: identity)
        let fingerprint = TLSConfiguration.fingerprint(of: certificate)

        return PairingCard(
            version: 1, deviceID: DeviceIdentity.deviceID(), deviceName: deviceName, role: role,
            certificateFingerprint: fingerprint, host: host, port: port)
    }
}
