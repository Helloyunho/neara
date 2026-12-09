//
//  IdentityProvisioningStore.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Security

@MainActor enum IdentityProvisioningStore {
    // MARK: - Private Properties

    private static let service = "neara.identity.provisioning.v1"
    private static let maximumRecordSize = 4096

    // MARK: - Private Methods

    private static func query(role: DeviceRole) -> [String: Any] {
        var attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: role == .host ? "host" : "client",
            kSecAttrSynchronizable as String: false,
        ]

        #if os(macOS)
            attributes[kSecUseDataProtectionKeychain as String] = true
        #endif

        return attributes
    }

    // MARK: - Methods

    static func load(role: DeviceRole) throws -> IdentityProvisioningRecord? {
        var attributes = query(role: role)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw IdentityContinuityError.keychainFailure(status) }

        guard let data = result as? Data, !data.isEmpty, data.count <= maximumRecordSize else {
            throw IdentityContinuityError.invalidRecord
        }

        let record = try JSONDecoder().decode(IdentityProvisioningRecord.self, from: data)
        try record.validate(expectedRole: role)
        return record
    }

    static func save(_ record: IdentityProvisioningRecord) throws {
        try record.validate(expectedRole: record.role)

        let data = try JSONEncoder().encode(record)
        guard data.count <= maximumRecordSize else { throw IdentityContinuityError.invalidRecord }

        var attributes = query(role: record.role)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw IdentityContinuityError.keychainFailure(status) }
    }
}
