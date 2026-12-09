//
//  DeviceIdentity.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

enum IdentityInitializationState: Equatable {
    case idle
    case initializing
    case ready
    case failed(String)
}

enum DeviceIdentity {
    static func deviceID() -> UUID {
        let defaults = UserDefaults.standard
        let key = "neara.localDeviceID"

        if let stored = defaults.string(forKey: key), let id = UUID(uuidString: stored) {
            return id
        }

        let id = UUID()

        defaults.set(id.uuidString, forKey: key)

        return id
    }
}
