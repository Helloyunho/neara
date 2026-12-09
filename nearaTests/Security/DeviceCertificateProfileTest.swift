import CryptoKit
//
//  DeviceCertificateProfileTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//
import Foundation
import Security
import Testing

@testable import neara_Server

@MainActor
@Suite struct DeviceCertificateProfileTest {
    private enum TestError: Error {
        case keyGenerationFailed
        case unexpectedAcceptance(String)
    }

    private static func makeTemporaryKey() throws -> SecKey {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String:
                kSecAttrKeyTypeECSECPrimeRandom,

            kSecAttrKeySizeInBits as String:
                256,

            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String:
                    false
            ],
        ]

        var error: Unmanaged<CFError>?

        guard
            let key = SecKeyCreateRandomKey(
                attributes as CFDictionary,
                &error
            )
        else {
            if let error {
                throw error.takeRetainedValue() as Error
            }

            throw TestError.keyGenerationFailed
        }

        return key
    }

    private static func makeCertificate(
        privateKey: SecKey,
        role: DeviceRole
    ) throws -> SecCertificate {
        let generated = try DeviceCertificate.generate(
            privateKey: privateKey,
            role: role
        )

        return try DeviceCertificate.secCertificate(
            from: generated
        )
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        let hostKey = try makeTemporaryKey()
        let clientKey = try makeTemporaryKey()

        let hostCertificate = try makeCertificate(
            privateKey: hostKey,
            role: .host
        )

        let clientCertificate = try makeCertificate(
            privateKey: clientKey,
            role: .client
        )

        try testValidCertificates(
            hostCertificate: hostCertificate,
            clientCertificate: clientCertificate
        )

        try testRoleMismatch(
            hostCertificate: hostCertificate,
            clientCertificate: clientCertificate
        )

        try testValidityPeriod(
            certificate: hostCertificate
        )

        try testKeyBinding(
            certificate: hostCertificate,
            correctKey: hostKey,
            wrongKey: clientKey
        )

        try testPeerVerification(
            hostCertificate: hostCertificate,
            clientCertificate: clientCertificate
        )

        print("[CertificateTest] All tests passed")
    }

    private static func testValidCertificates(
        hostCertificate: SecCertificate,
        clientCertificate: SecCertificate
    ) throws {
        try DeviceCertificateProfile.validate(
            hostCertificate,
            role: .host
        )

        print("[CertificateTest] Valid host certificate: PASS")

        try DeviceCertificateProfile.validate(
            clientCertificate,
            role: .client
        )

        print("[CertificateTest] Valid client certificate: PASS")
    }

    private static func testRoleMismatch(
        hostCertificate: SecCertificate,
        clientCertificate: SecCertificate
    ) throws {
        do {
            try DeviceCertificateProfile.validate(
                hostCertificate,
                role: .client
            )

            throw TestError.unexpectedAcceptance(
                "Host certificate accepted as client"
            )
        } catch DeviceCertificateStoreError.invalidCertificateRole {
            print("[CertificateTest] Host as client rejected: PASS")
        }

        do {
            try DeviceCertificateProfile.validate(
                clientCertificate,
                role: .host
            )

            throw TestError.unexpectedAcceptance(
                "Client certificate accepted as host"
            )
        } catch DeviceCertificateStoreError.invalidCertificateRole {
            print("[CertificateTest] Client as host rejected: PASS")
        }
    }
    private static func testValidityPeriod(
        certificate: SecCertificate
    ) throws {
        let now = Date()

        let yesterday = now.addingTimeInterval(
            -24 * 60 * 60
        )

        do {
            try DeviceCertificateProfile.validate(
                certificate,
                role: .host,
                now: yesterday
            )

            throw TestError.unexpectedAcceptance(
                "Certificate accepted before validity period"
            )
        } catch DeviceCertificateStoreError.certificateNotYetValid {
            print("[CertificateTest] Not-yet-valid certificate rejected: PASS")
        }

        let future = now.addingTimeInterval(
            366 * 24 * 60 * 60
        )

        do {
            try DeviceCertificateProfile.validate(
                certificate,
                role: .host,
                now: future
            )

            throw TestError.unexpectedAcceptance(
                "Expired certificate accepted"
            )
        } catch DeviceCertificateStoreError.certificateExpired {
            print("[CertificateTest] Expired certificate rejected: PASS")
        }
    }
    private static func testKeyBinding(
        certificate: SecCertificate,
        correctKey: SecKey,
        wrongKey: SecKey
    ) throws {
        try DeviceCertificateStore.validate(
            certificate,
            privateKey: correctKey,
            role: .host
        )

        print("[CertificateTest] Correct key binding: PASS")

        do {
            try DeviceCertificateStore.validate(
                certificate,
                privateKey: wrongKey,
                role: .host
            )

            throw TestError.unexpectedAcceptance(
                "Certificate accepted with wrong private key"
            )
        } catch DeviceCertificateError.publicKeyMismatch {
            print("[CertificateTest] Wrong key binding rejected: PASS")
        }
    }

    private static func testPeerVerification(
        hostCertificate: SecCertificate,
        clientCertificate: SecCertificate
    ) throws {
        let hostFingerprint = Data(
            SHA256.hash(
                data: SecCertificateCopyData(
                    hostCertificate
                ) as Data
            )
        )

        let clientFingerprint = Data(
            SHA256.hash(
                data: SecCertificateCopyData(
                    clientCertificate
                ) as Data
            )
        )

        // MARK: - Valid peers

        try TLSPeerVerifier.validate(
            certificate: hostCertificate,
            expectedFingerprint: hostFingerprint,
            expectedRole: .host
        )

        print("[PeerTest] Valid host peer: PASS")

        try TLSPeerVerifier.validate(
            certificate: clientCertificate,
            expectedFingerprint: clientFingerprint,
            expectedRole: .client
        )

        print("[PeerTest] Valid client peer: PASS")

        // MARK: - Incorrect fingerprint

        do {
            try TLSPeerVerifier.validate(
                certificate: hostCertificate,
                expectedFingerprint: clientFingerprint,
                expectedRole: .host
            )

            throw TestError.unexpectedAcceptance(
                "Incorrect fingerprint accepted"
            )
        } catch TLSPeerVerificationError.fingerprintMismatch {
            print("[PeerTest] Incorrect fingerprint rejected: PASS")
        }

        // MARK: - Invalid fingerprint size

        do {
            try TLSPeerVerifier.validate(
                certificate: hostCertificate,
                expectedFingerprint: Data(
                    repeating: 0,
                    count: 31
                ),
                expectedRole: .host
            )

            throw TestError.unexpectedAcceptance(
                "Invalid fingerprint size accepted"
            )
        } catch TLSPeerVerificationError.invalidFingerprint {
            print("[PeerTest] Invalid fingerprint size rejected: PASS")
        }

        // MARK: - Correct pin, incorrect role

        do {
            try TLSPeerVerifier.validate(
                certificate: hostCertificate,
                expectedFingerprint: hostFingerprint,
                expectedRole: .client
            )

            throw TestError.unexpectedAcceptance(
                "Incorrect peer role accepted"
            )
        } catch DeviceCertificateStoreError.invalidCertificateRole {
            print("[PeerTest] Correct pin with wrong role rejected: PASS")
        }

        // MARK: - Correct pin, expired certificate

        let future = Date().addingTimeInterval(
            366 * 24 * 60 * 60
        )

        do {
            try TLSPeerVerifier.validate(
                certificate: hostCertificate,
                expectedFingerprint: hostFingerprint,
                expectedRole: .host,
                now: future
            )

            throw TestError.unexpectedAcceptance(
                "Expired pinned certificate accepted"
            )
        } catch DeviceCertificateStoreError.certificateExpired {
            print("[PeerTest] Expired pinned certificate rejected: PASS")
        }

        // MARK: - Correct pin, not yet valid

        let past = Date().addingTimeInterval(
            -24 * 60 * 60
        )

        do {
            try TLSPeerVerifier.validate(
                certificate: hostCertificate,
                expectedFingerprint: hostFingerprint,
                expectedRole: .host,
                now: past
            )

            throw TestError.unexpectedAcceptance(
                "Not-yet-valid pinned certificate accepted"
            )
        } catch DeviceCertificateStoreError.certificateNotYetValid {
            print("[PeerTest] Not-yet-valid pinned certificate rejected: PASS")
        }
    }
}
