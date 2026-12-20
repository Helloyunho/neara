//
//  TrustedDeviceStore.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation
import Security

@MainActor enum TrustedDeviceStore {
    // MARK: - Private Properties

    private static let service = "neara.trusted-devices.v2"
    private static let maximumRecordSize = 8192

    // MARK: - Private Methods

    private static func rolePrefix(for role: DeviceRole) -> String {
        role == .host ? "host" : "client"
    }

    private static func account(for role: DeviceRole, fingerprint: Data) -> String {
        "\(rolePrefix(for: role)):\(hexString(for: fingerprint))"
    }

    private static func hexString(for data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func baseQuery() -> [String: Any] {
        var attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false,
        ]

        KeychainBackend.apply(to: &attributes)

        return attributes
    }

    private static func query(for role: DeviceRole, fingerprint: Data) -> [String: Any] {
        var attributes = baseQuery()
        attributes[kSecAttrAccount as String] = account(for: role, fingerprint: fingerprint)
        return attributes
    }

    // MARK: - Methods

    static func storedDeviceCount(localRole: DeviceRole) throws -> Int {
        var attributes = baseQuery()
        attributes[kSecReturnAttributes as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitAll

        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return 0 }
        guard status == errSecSuccess else { throw TrustedDeviceError.keychainFailure(status) }

        let items: [[String: Any]]
        if let array = result as? [[String: Any]] {
            items = array
        } else if let single = result as? [String: Any] {
            items = [single]
        } else {
            throw TrustedDeviceError.invalidRecord
        }

        let prefix = rolePrefix(for: localRole) + ":"
        return items.reduce(into: 0) { count, item in
            if let account = item[kSecAttrAccount as String] as? String, account.hasPrefix(prefix) {
                count += 1
            }
        }
    }

    static func loadDirectory(localRole: DeviceRole, localFingerprint: Data) throws
        -> TrustedDeviceDirectory
    {
        // macOS's legacy login keychain rejects combining kSecReturnData with
        // kSecMatchLimitAll (-50 / errSecParam), so list attributes first and
        // fetch each matching item's data individually.
        var attributes = baseQuery()
        attributes[kSecReturnAttributes as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitAll

        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        var directory = TrustedDeviceDirectory()
        if status != errSecItemNotFound {
            guard status == errSecSuccess else { throw TrustedDeviceError.keychainFailure(status) }

            let items: [[String: Any]]
            if let array = result as? [[String: Any]] {
                items = array
            } else if let single = result as? [String: Any] {
                items = [single]
            } else {
                throw TrustedDeviceError.invalidRecord
            }

            let prefix = rolePrefix(for: localRole) + ":"

            for item in items {
                guard let itemAccount = item[kSecAttrAccount as String] as? String,
                    itemAccount.hasPrefix(prefix)
                else { continue }

                var dataQuery = baseQuery()
                dataQuery[kSecAttrAccount as String] = itemAccount
                dataQuery[kSecReturnData as String] = true
                dataQuery[kSecMatchLimit as String] = kSecMatchLimitOne

                var dataResult: CFTypeRef?
                let dataStatus = SecItemCopyMatching(dataQuery as CFDictionary, &dataResult)
                guard dataStatus == errSecSuccess else {
                    throw TrustedDeviceError.keychainFailure(dataStatus)
                }

                guard let data = dataResult as? Data, !data.isEmpty,
                    data.count <= maximumRecordSize
                else { throw TrustedDeviceError.invalidRecord }

                let device = try JSONDecoder().decode(TrustedDevice.self, from: data)

                try device.validate(localRole: localRole, localFingerprint: localFingerprint)

                guard itemAccount == account(for: localRole, fingerprint: device.fingerprint) else {
                    throw TrustedDeviceError.invalidRecord
                }

                try directory.upsert(device)
            }
        }

        return directory
    }

    static func save(_ device: TrustedDevice, localRole: DeviceRole, localFingerprint: Data) throws
    {
        try device.validate(localRole: localRole, localFingerprint: localFingerprint)

        let data = try JSONEncoder().encode(device)

        guard !data.isEmpty, data.count <= maximumRecordSize else {
            throw TrustedDeviceError.recordTooLarge
        }

        let itemQuery = query(for: localRole, fingerprint: device.fingerprint)
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(
            itemQuery as CFDictionary, updateAttributes as CFDictionary)

        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw TrustedDeviceError.keychainFailure(updateStatus)
        }

        let existingCount = try storedDeviceCount(localRole: localRole)
        guard existingCount < TrustedDeviceDirectory.maximumDevices else {
            throw TrustedDeviceError.recordTooLarge
        }

        var addAttributes = itemQuery
        addAttributes[kSecValueData as String] = data
        addAttributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let addStatus = SecItemAdd(addAttributes as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw TrustedDeviceError.keychainFailure(addStatus)
        }
    }

    static func remove(fingerprint: Data, localRole: DeviceRole) throws {
        guard fingerprint.count == 32 else { throw TrustedDeviceError.invalidFingerprint }

        let attributes = query(for: localRole, fingerprint: fingerprint)
        let status = SecItemDelete(attributes as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TrustedDeviceError.keychainFailure(status)
        }
    }
}
