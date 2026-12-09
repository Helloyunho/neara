//
//  DeviceCertificate.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation
import Security
import SwiftASN1
import X509

enum DeviceCertificateError: Error {
    case certificateCreationFailed
    case publicKeyMismatch
}

@MainActor enum DeviceCertificate {
    static func generate(privateKey: SecKey, role: DeviceRole) throws -> Certificate {
        let signingKey = try Certificate.PrivateKey(privateKey)
        let commonName = role == .host ? "Neara Host" : "Neara Client"
        let name = try DistinguishedName { CommonName(commonName) }
        let extensions = try Certificate.Extensions {
            Critical(BasicConstraints.notCertificateAuthority)

            Critical(KeyUsage(digitalSignature: true))

            try ExtendedKeyUsage([role == .host ? .serverAuth : .clientAuth])
        }
        let now = Date()

        return try Certificate(
            version: .v3, serialNumber: Certificate.SerialNumber(), publicKey: signingKey.publicKey,
            notValidBefore: now.addingTimeInterval(-60),
            notValidAfter: now.addingTimeInterval(365 * 24 * 60 * 60),
            issuer: name, subject: name,
            signatureAlgorithm: .ecdsaWithSHA256, extensions: extensions,
            issuerPrivateKey: signingKey)
    }

    static func derData(from certificate: Certificate) throws -> Data {
        var serializer = DER.Serializer()

        try serializer.serialize(certificate)

        return Data(serializer.serializedBytes)
    }

    static func secCertificate(from certificate: Certificate) throws -> SecCertificate {
        let data = try derData(from: certificate)

        guard let result = SecCertificateCreateWithData(nil, data as CFData) else {
            throw DeviceCertificateError.certificateCreationFailed
        }

        return result
    }

    static func verifyKeyBinding(certificate: SecCertificate, privateKey: SecKey) throws {
        guard let certificatePublicKey = SecCertificateCopyKey(certificate) else {
            throw DeviceCertificateError.publicKeyMismatch
        }

        var error: Unmanaged<CFError>?

        guard
            let certificatePublicData = SecKeyCopyExternalRepresentation(
                certificatePublicKey, &error)
        else {
            if let error { throw error.takeRetainedValue() as Error }

            throw DeviceCertificateError.publicKeyMismatch
        }

        let expectedPublicData = try DeviceKeyStore.publicKeyData(from: privateKey)
        guard certificatePublicData as Data == expectedPublicData else {
            throw DeviceCertificateError.publicKeyMismatch
        }
    }
}
