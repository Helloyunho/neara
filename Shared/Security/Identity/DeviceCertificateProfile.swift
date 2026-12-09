//
//  DeviceCertificateProfile.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Security
import SwiftASN1
import X509

enum DeviceCertificateProfile {
    static func validate(_ certificate: SecCertificate, role: DeviceRole, now: Date = Date()) throws
    {
        let data = SecCertificateCopyData(certificate) as Data
        let parsed = try Certificate(derEncoded: Array(data))

        // MARK: - Validity period

        guard now >= parsed.notValidBefore else {
            throw DeviceCertificateStoreError.certificateNotYetValid
        }

        guard now <= parsed.notValidAfter else {
            throw DeviceCertificateStoreError.certificateExpired
        }

        // MARK: - Certificate profile

        guard parsed.version == .v3, parsed.issuer == parsed.subject,
            parsed.signatureAlgorithm == .ecdsaWithSHA256
        else { throw DeviceCertificateStoreError.invalidCertificateProfile }

        // MARK: - Public key profile

        guard let publicKey = SecCertificateCopyKey(certificate),
            let attributes = SecKeyCopyAttributes(publicKey) as? [String: Any],
            let keyType = attributes[kSecAttrKeyType as String] as? String,
            keyType == (kSecAttrKeyTypeECSECPrimeRandom as String),
            let keySize = attributes[kSecAttrKeySizeInBits as String] as? Int,
            keySize == 256
        else { throw DeviceCertificateStoreError.invalidCertificateProfile }

        // MARK: - Self-signature

        guard parsed.publicKey.isValidSignature(parsed.signature, for: parsed) else {
            throw DeviceCertificateStoreError.invalidCertificateSignature
        }

        // MARK: - Role

        let expectedName = try DistinguishedName {
            CommonName(role == .host ? "Neara Host" : "Neara Client")
        }

        guard parsed.subject == expectedName else {
            throw DeviceCertificateStoreError.invalidCertificateRole
        }

        // MARK: - Extensions

        let expectedExtensions = try Certificate.Extensions {
            Critical(BasicConstraints.notCertificateAuthority)
            Critical(KeyUsage(digitalSignature: true))
            try ExtendedKeyUsage([role == .host ? .serverAuth : .clientAuth])
        }

        guard parsed.extensions == expectedExtensions else {
            throw DeviceCertificateStoreError.invalidCertificateProfile
        }
    }
}
