//
//  DeviceIdentityStore.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation
import Security
import os

enum DeviceIdentityStoreError: Error {
    case missingPrivateKey
    case identityCreationFailed
    case certificateRetrievalFailed(OSStatus)
    case privateKeyRetrievalFailed(OSStatus)
    case certificateMismatch
    case privateKeyMismatch
    case signatureVerificationFailed
}

@MainActor enum DeviceIdentityStore {
    // MARK: - Private Methods

    private static func provisionOrLoadIdentity(role: DeviceRole) throws -> SecIdentity {
        let certificate = try DeviceCertificateStore.loadOrCreate(role: role)

        guard let privateKey = try DeviceKeyStore.load() else {
            throw DeviceIdentityStoreError.missingPrivateKey
        }

        try DeviceCertificateStore.validate(certificate, privateKey: privateKey, role: role)

        guard let identity = SecIdentityCreate(nil, certificate, privateKey) else {
            throw DeviceIdentityStoreError.identityCreationFailed
        }

        try validate(
            identity, expectedCertificate: certificate, expectedPrivateKey: privateKey, role: role)

        return identity
    }

    private static func loadExistingIdentity(
        privateKey: SecKey, certificate: SecCertificate, role: DeviceRole
    ) throws -> SecIdentity {
        try DeviceCertificateStore.validate(certificate, privateKey: privateKey, role: role)

        guard let identity = SecIdentityCreate(nil, certificate, privateKey) else {
            throw DeviceIdentityStoreError.identityCreationFailed
        }

        try validate(
            identity, expectedCertificate: certificate, expectedPrivateKey: privateKey, role: role)

        return identity
    }

    // MARK: - Methods

    static func loadOrCreate(role: DeviceRole) throws -> SecIdentity {
        let record = try IdentityProvisioningStore.load(role: role)
        let privateKey = try DeviceKeyStore.load()
        let certificate = try DeviceCertificateStore.load(role: role)

        // CASE 1: Previously provisioned identity.

        if let record {
            guard let privateKey else { throw IdentityContinuityError.missingPrivateKey }
            guard let certificate else { throw IdentityContinuityError.missingCertificate }

            try IdentityContinuity.verify(
                record: record, privateKey: privateKey, certificate: certificate, role: role)

            let identity = try loadExistingIdentity(
                privateKey: privateKey, certificate: certificate, role: role)

            NearaLog.security.info("Continuity verified")

            return identity
        }

        // CASE 2: Existing identity from an older
        // Neara version, without provisioning record.

        if let privateKey, let certificate {
            let identity = try loadExistingIdentity(
                privateKey: privateKey, certificate: certificate, role: role)
            let newRecord = try IdentityContinuity.makeRecord(
                privateKey: privateKey, certificate: certificate, role: role)

            // Validate any existing trust before
            // adopting the identity.

            _ = try TrustedDeviceStore.loadDirectory(
                localRole: role, localFingerprint: newRecord.certificateFingerprint)

            try IdentityProvisioningStore.save(newRecord)

            NearaLog.security.info("Existing identity migrated")

            return identity
        }

        // CASE 3: Identity missing or incomplete.

        guard try TrustedDeviceStore.storedDeviceCount(localRole: role) == 0 else {
            throw IdentityContinuityError.orphanedTrust
        }

        guard privateKey == nil, certificate == nil else {
            throw IdentityContinuityError.incompleteIdentity
        }

        // CASE 4: Genuine initial provisioning.

        let identity = try provisionOrLoadIdentity(role: role)
        let newPrivateKey = try self.privateKey(from: identity)
        let newCertificate = try self.certificate(from: identity)
        let newRecord = try IdentityContinuity.makeRecord(
            privateKey: newPrivateKey, certificate: newCertificate, role: role)

        try IdentityProvisioningStore.save(newRecord)

        NearaLog.security.info("Initial provisioning completed")

        return identity
    }

    static func certificate(from identity: SecIdentity) throws -> SecCertificate {
        var certificate: SecCertificate?
        let status = SecIdentityCopyCertificate(identity, &certificate)

        guard status == errSecSuccess, let certificate else {
            throw DeviceIdentityStoreError.certificateRetrievalFailed(status)
        }

        return certificate
    }

    static func privateKey(from identity: SecIdentity) throws -> SecKey {
        var privateKey: SecKey?
        let status = SecIdentityCopyPrivateKey(identity, &privateKey)

        guard status == errSecSuccess, let privateKey else {
            throw DeviceIdentityStoreError.privateKeyRetrievalFailed(status)
        }

        return privateKey
    }

    static func validate(
        _ identity: SecIdentity, expectedCertificate: SecCertificate, expectedPrivateKey: SecKey,
        role: DeviceRole
    ) throws {
        let certificate = try certificate(from: identity)
        let privateKey = try privateKey(from: identity)
        guard
            SecCertificateCopyData(certificate) as Data == SecCertificateCopyData(
                expectedCertificate) as Data
        else { throw DeviceIdentityStoreError.certificateMismatch }

        let actualPublicData = try DeviceKeyStore.publicKeyData(from: privateKey)
        let expectedPublicData = try DeviceKeyStore.publicKeyData(from: expectedPrivateKey)
        guard actualPublicData == expectedPublicData else {
            throw DeviceIdentityStoreError.privateKeyMismatch
        }

        try DeviceCertificateStore.validate(certificate, privateKey: privateKey, role: role)

        let challenge = try PairingSecret.generate()
        let signature = try DeviceKeyStore.sign(challenge, using: privateKey)
        guard let publicKey = SecCertificateCopyKey(certificate),
            DeviceKeyStore.verify(challenge, signature: signature, using: publicKey)
        else { throw DeviceIdentityStoreError.signatureVerificationFailed }
    }
}
