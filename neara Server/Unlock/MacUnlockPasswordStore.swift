//
//  MacUnlockPasswordStore.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import Security

enum MacUnlockPasswordStoreError: Error {
    case keychainFailure(OSStatus)
    case invalidData
}

/// The only place the Mac login password is kept: one Keychain item,
/// this device only, never synced, never written anywhere else.
enum MacUnlockPasswordStore {
    // MARK: - Private Properties

    private static let service = "neara.mac-unlock.login-password"
    private static let account = "login"

    // MARK: - Private Methods

    private static func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false,
        ]
        KeychainBackend.apply(to: &query)
        return query
    }

    // MARK: - Methods

    static var isStored: Bool {
        var query = baseQuery()
        query[kSecReturnAttributes as String] = true

        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func save(_ password: Data) throws {
        guard !password.isEmpty else { throw MacUnlockPasswordStoreError.invalidData }

        var attributes = baseQuery()
        attributes[kSecValueData as String] = password
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        var status = SecItemAdd(attributes as CFDictionary, nil)

        if status == errSecDuplicateItem {
            status = SecItemUpdate(
                baseQuery() as CFDictionary,
                [
                    kSecValueData as String: password,
                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                ] as CFDictionary)
        }

        guard status == errSecSuccess else {
            throw MacUnlockPasswordStoreError.keychainFailure(status)
        }
    }

    static func load() throws -> Data {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess else {
            throw MacUnlockPasswordStoreError.keychainFailure(status)
        }

        guard let data = result as? Data, !data.isEmpty else {
            throw MacUnlockPasswordStoreError.invalidData
        }

        return data
    }

    static func delete() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)

        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw MacUnlockPasswordStoreError.keychainFailure(status)
        }
    }
}
