//
//  DeviceKeyStore.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import CryptoKit
import Foundation
import Security

enum DeviceKeyStoreError: Error {
    case lookupFailed(OSStatus)
    case generationFailed
    case invalidKeyReference
    case publicKeyUnavailable
    case publicKeyExportFailed
    case unsupportedAlgorithm
    case signatureFailed
}

@MainActor enum DeviceKeyStore {
    // MARK: - Private Properties

    private static let tag = Data("neara.identity.private-key.v1".utf8)

    // MARK: - Private Methods

    private static func generate() throws -> SecKey {
        var privateKeyAttributes: [String: Any] = [
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: tag,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        privateKeyAttributes[kSecAttrSynchronizable as String] = false

        var attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: privateKeyAttributes,
        ]

        #if os(macOS)
            attributes[kSecUseDataProtectionKeychain as String] = true
        #endif

        var error: Unmanaged<CFError>?

        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            if let error { throw error.takeRetainedValue() as Error }

            throw DeviceKeyStoreError.generationFailed
        }

        return privateKey
    }

    // MARK: - Methods

    static func load() throws -> SecKey? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrSynchronizable as String: false,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        #if os(macOS)
            query[kSecUseDataProtectionKeychain as String] = true
        #endif

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw DeviceKeyStoreError.lookupFailed(status) }
        guard let result, CFGetTypeID(result) == SecKeyGetTypeID() else {
            throw DeviceKeyStoreError.invalidKeyReference
        }

        return (result as! SecKey)
    }

    static func loadOrCreate() throws -> SecKey {
        if let existingKey = try load() { return existingKey }

        return try generate()
    }

    static func publicKey(from privateKey: SecKey) throws -> SecKey {
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw DeviceKeyStoreError.publicKeyUnavailable
        }

        return publicKey
    }

    static func publicKeyData(from privateKey: SecKey) throws -> Data {
        let publicKey = try publicKey(from: privateKey)
        var error: Unmanaged<CFError>?

        guard let representation = SecKeyCopyExternalRepresentation(publicKey, &error) else {
            if let error { throw error.takeRetainedValue() as Error }

            throw DeviceKeyStoreError.publicKeyExportFailed
        }

        return representation as Data
    }

    static func publicKeyFingerprint(from privateKey: SecKey) throws -> Data {
        let data = try publicKeyData(from: privateKey)

        return Data(SHA256.hash(data: data))
    }

    static func sign(_ data: Data, using privateKey: SecKey) throws -> Data {
        let algorithm: SecKeyAlgorithm = .ecdsaSignatureMessageX962SHA256

        guard SecKeyIsAlgorithmSupported(privateKey, .sign, algorithm) else {
            throw DeviceKeyStoreError.unsupportedAlgorithm
        }

        var error: Unmanaged<CFError>?

        guard let signature = SecKeyCreateSignature(privateKey, algorithm, data as CFData, &error)
        else {
            if let error { throw error.takeRetainedValue() as Error }

            throw DeviceKeyStoreError.signatureFailed
        }

        return signature as Data
    }

    static func verify(_ data: Data, signature: Data, using publicKey: SecKey) -> Bool {
        let algorithm: SecKeyAlgorithm = .ecdsaSignatureMessageX962SHA256

        guard SecKeyIsAlgorithmSupported(publicKey, .verify, algorithm) else { return false }

        return SecKeyVerifySignature(publicKey, algorithm, data as CFData, signature as CFData, nil)
    }
}
