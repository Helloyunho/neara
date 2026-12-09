//
//  IdentityContinuity.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Security

@MainActor enum IdentityContinuity {
    static func makeRecord(privateKey: SecKey, certificate: SecCertificate, role: DeviceRole) throws
        -> IdentityProvisioningRecord
    {
        let keyFingerprint = try DeviceKeyStore.publicKeyFingerprint(from: privateKey)
        let certificateFingerprint = TLSConfiguration.fingerprint(of: certificate)

        return IdentityProvisioningRecord(
            version: 1, role: role, publicKeyFingerprint: keyFingerprint,
            certificateFingerprint: certificateFingerprint, provisionedAt: Date())
    }

    static func verify(
        record: IdentityProvisioningRecord, role: DeviceRole, publicKeyFingerprint: Data,
        certificateFingerprint: Data
    ) throws {
        try record.validate(expectedRole: role)

        guard publicKeyFingerprint == record.publicKeyFingerprint else {
            throw IdentityContinuityError.publicKeyChanged
        }

        guard certificateFingerprint == record.certificateFingerprint else {
            throw IdentityContinuityError.certificateChanged
        }
    }

    static func verify(
        record: IdentityProvisioningRecord, privateKey: SecKey, certificate: SecCertificate,
        role: DeviceRole
    ) throws {
        let keyFingerprint = try DeviceKeyStore.publicKeyFingerprint(from: privateKey)
        let certificateFingerprint = TLSConfiguration.fingerprint(of: certificate)

        try verify(
            record: record, role: role, publicKeyFingerprint: keyFingerprint,
            certificateFingerprint: certificateFingerprint)

        try DeviceCertificateStore.validate(certificate, privateKey: privateKey, role: role)
    }
}

struct IdentityProvisioningRecord: Codable, Equatable {
    let version: UInt8

    let role: DeviceRole

    let publicKeyFingerprint: Data
    let certificateFingerprint: Data

    let provisionedAt: Date
}

enum IdentityContinuityError: Error {
    case invalidRecord
    case unsupportedVersion
    case roleMismatch
    case missingPrivateKey
    case missingCertificate
    case incompleteIdentity
    case publicKeyChanged
    case certificateChanged
    case orphanedTrust
    case keychainFailure(OSStatus)
}

extension IdentityProvisioningRecord {
    func validate(expectedRole: DeviceRole) throws {
        guard version == 1 else { throw IdentityContinuityError.unsupportedVersion }

        guard role == expectedRole else { throw IdentityContinuityError.roleMismatch }

        guard publicKeyFingerprint.count == 32, certificateFingerprint.count == 32,
            provisionedAt.timeIntervalSince1970.isFinite
        else { throw IdentityContinuityError.invalidRecord }
    }
}

extension IdentityContinuityError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .missingPrivateKey: return String(localized: "The original private key is missing.")

        case .missingCertificate: return String(localized: "The original certificate is missing.")

        case .publicKeyChanged:
            return String(localized: "The device's cryptographic key has changed.")

        case .certificateChanged: return String(localized: "The device's certificate has changed.")

        case .incompleteIdentity: return String(localized: "The stored identity is incomplete.")

        case .orphanedTrust:
            return String(localized: "Trusted devices exist, but the local identity is incomplete.")

        case .invalidRecord:
            return String(localized: "The identity provisioning record is invalid.")

        case .unsupportedVersion:
            return String(localized: "The identity record version is unsupported.")

        case .roleMismatch:
            return String(localized: "The identity record belongs to a different device role.")

        case .keychainFailure(let status):
            return String(
                localized: "Unable to access the identity record (\(Int(status))).",
                comment: "The argument is a Keychain error code.")
        }
    }
}
