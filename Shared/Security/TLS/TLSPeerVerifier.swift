//
//  TLSPeerVerifier.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import CryptoKit
import Foundation
import Security

enum TLSPeerVerificationError: Error {
    case invalidFingerprint
    case missingCertificate
    case fingerprintMismatch
}

enum TLSPeerVerifier {
    static func validate(
        certificate: SecCertificate, expectedFingerprint: Data, expectedRole: DeviceRole,
        now: Date = Date()
    ) throws {
        guard expectedFingerprint.count == 32 else {
            throw TLSPeerVerificationError.invalidFingerprint
        }

        let certificateData = SecCertificateCopyData(certificate) as Data
        let actualFingerprint = Data(SHA256.hash(data: certificateData))

        guard actualFingerprint == expectedFingerprint else {
            throw TLSPeerVerificationError.fingerprintMismatch
        }

        try DeviceCertificateProfile.validate(certificate, role: expectedRole, now: now)
    }

    static func validate(
        trust: SecTrust, expectedFingerprint: Data, expectedRole: DeviceRole, now: Date = Date()
    ) throws {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
            let certificate = chain.first
        else { throw TLSPeerVerificationError.missingCertificate }

        try validate(
            certificate: certificate, expectedFingerprint: expectedFingerprint,
            expectedRole: expectedRole, now: now)
    }

    @discardableResult static func validate(
        certificate: SecCertificate, allowedFingerprints: Set<Data>, expectedRole: DeviceRole,
        now: Date = Date()
    ) throws -> Data {
        guard !allowedFingerprints.isEmpty, allowedFingerprints.allSatisfy({ $0.count == 32 })
        else { throw TLSPeerVerificationError.invalidFingerprint }

        let certificateData = SecCertificateCopyData(certificate) as Data
        let actualFingerprint = Data(SHA256.hash(data: certificateData))

        guard allowedFingerprints.contains(actualFingerprint) else {
            throw TLSPeerVerificationError.fingerprintMismatch
        }

        try DeviceCertificateProfile.validate(certificate, role: expectedRole, now: now)

        return actualFingerprint
    }

    @discardableResult static func validate(
        trust: SecTrust, allowedFingerprints: Set<Data>, expectedRole: DeviceRole,
        now: Date = Date()
    ) throws -> Data {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
            let certificate = chain.first
        else { throw TLSPeerVerificationError.missingCertificate }

        return try validate(
            certificate: certificate, allowedFingerprints: allowedFingerprints,
            expectedRole: expectedRole, now: now)
    }
}
