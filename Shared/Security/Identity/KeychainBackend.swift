//
//  KeychainBackend.swift
//  neara
//
//  Created by Helloyunho on 12/20/26.
//

import Foundation
import Security
import os

/// Selects the right macOS keychain backend for the current binary's signature.
///
/// Properly provisioned builds (Developer ID / Apple Development with a
/// provisioning profile) use the Data Protection Keychain. Free Personal Team
/// or ad-hoc local builds lack a macOS provisioning profile and fail with
/// `errSecMissingEntitlement` (-34018), so they fall back to the login keychain.
enum KeychainBackend {
    #if os(macOS)
        static let usesDataProtectionKeychain: Bool = {
            let probe: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "neara.keychain.probe.v1",
                kSecAttrAccount as String: "probe",
                kSecValueData as String: Data([1]),
                kSecUseDataProtectionKeychain as String: true,
            ]
            let status = SecItemAdd(probe as CFDictionary, nil)

            if status == errSecSuccess || status == errSecDuplicateItem {
                var cleanup = probe
                cleanup.removeValue(forKey: kSecValueData as String)
                SecItemDelete(cleanup as CFDictionary)
                return true
            }

            if status == errSecMissingEntitlement {
                NearaLog.security.warning(
                    "Data Protection Keychain unavailable (-34018); falling back to login keychain"
                )
                return false
            }

            return true
        }()
    #endif

    static func apply(to attributes: inout [String: Any]) {
        #if os(macOS)
            if usesDataProtectionKeychain {
                attributes[kSecUseDataProtectionKeychain as String] = true
            }
        #endif
    }
}
