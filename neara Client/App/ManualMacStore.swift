//
//  ManualMacStore.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import os

@MainActor enum ManualMacStore {

    static let storageKey = "neara.manualMacs.v1"

    static func load(userDefaults: UserDefaults = .standard) -> [ManualMac] {
        guard let data = userDefaults.data(forKey: storageKey), !data.isEmpty else { return [] }

        do { return try JSONDecoder().decode([ManualMac].self, from: data) } catch {
            NearaLog.app.error(
                "ManualMacStore failed to decode manual Macs: \(String(describing: error), privacy: .public)"
            )
            return []
        }
    }

    static func save(_ macs: [ManualMac], userDefaults: UserDefaults = .standard) {
        do {
            let data = try JSONEncoder().encode(macs)
            userDefaults.set(data, forKey: storageKey)
        } catch {
            NearaLog.app.error(
                "ManualMacStore failed to encode manual Macs: \(String(describing: error), privacy: .public)"
            )
        }
    }
}
