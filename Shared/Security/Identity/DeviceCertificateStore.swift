//
//  DeviceCertificateStore.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation
import Security
import os

enum DeviceCertificateStoreError: Error {
    case lookupFailed(OSStatus)
    case storageFailed(OSStatus)
    case invalidCertificateReference
    case multipleCertificatesFound
    case missingPrivateKey
    case certificateNotYetValid
    case certificateExpired
    case invalidCertificateRole
    case invalidCertificateSignature
    case invalidCertificateProfile
}

@MainActor enum DeviceCertificateStore {
    // MARK: - Private Methods

    private static func label(for role: DeviceRole) -> String {
        switch role {
        case .host: return "neara.identity.host.certificate.v1"

        case .client: return "neara.identity.client.certificate.v1"
        }
    }

    private static func save(_ certificate: SecCertificate, role: DeviceRole) throws {
        var attributes: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate,
            kSecAttrLabel as String: label(for: role),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
        ]

        #if os(macOS)
            attributes[kSecUseDataProtectionKeychain as String] = true
        #endif

        let status = SecItemAdd(attributes as CFDictionary, nil)

        guard status == errSecSuccess else {
            throw DeviceCertificateStoreError.storageFailed(status)
        }
    }

    // MARK: - Methods

    static func load(role: DeviceRole) throws -> SecCertificate? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: label(for: role),
            kSecAttrSynchronizable as String: false,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]

        #if os(macOS)
            query[kSecUseDataProtectionKeychain as String] = true
        #endif

        var result: CFTypeRef?

        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }

        guard status == errSecSuccess else {
            throw DeviceCertificateStoreError.lookupFailed(status)
        }

        guard let certificates = result as? [SecCertificate] else {
            throw DeviceCertificateStoreError.invalidCertificateReference
        }

        guard certificates.count == 1 else {
            throw DeviceCertificateStoreError.multipleCertificatesFound
        }

        return certificates[0]
    }

    static func validate(
        _ certificate: SecCertificate, privateKey: SecKey, role: DeviceRole, now: Date = Date()
    ) throws {
        try DeviceCertificate.verifyKeyBinding(certificate: certificate, privateKey: privateKey)

        try DeviceCertificateProfile.validate(certificate, role: role, now: now)
    }

    static func loadOrCreate(role: DeviceRole) throws -> SecCertificate {
        if let existing = try load(role: role) {
            guard let privateKey = try DeviceKeyStore.load() else {
                throw DeviceCertificateStoreError.missingPrivateKey
            }

            try validate(existing, privateKey: privateKey, role: role)

            NearaLog.security.info("Loaded existing certificate")

            return existing
        }

        let privateKey = try DeviceKeyStore.loadOrCreate()
        let generated = try DeviceCertificate.generate(privateKey: privateKey, role: role)
        let certificate = try DeviceCertificate.secCertificate(from: generated)

        try validate(certificate, privateKey: privateKey, role: role)
        try save(certificate, role: role)

        guard let persisted = try load(role: role) else {
            throw DeviceCertificateStoreError.invalidCertificateReference
        }

        try validate(persisted, privateKey: privateKey, role: role)

        guard CFEqual(persisted, certificate) else {
            throw DeviceCertificateStoreError.invalidCertificateReference
        }

        NearaLog.security.info("Generated and saved certificate")

        return persisted
    }
}
