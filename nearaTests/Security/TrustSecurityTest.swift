//
//  TrustSecurityTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//
import Foundation
import Testing

@testable import neara_Server

@MainActor
@Suite struct TrustSecurityTest {
    private enum TestError: Error {
        case unexpectedAcceptance(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        try testIdentityContinuity()
        try testTrustedDeviceBinding()
        try testPairingCards()
        try testPairingInvitations()

        print("[TrustTest] All tests passed")
    }

    private static func testIdentityContinuity() throws {
        let keyFingerprint = Data(
            repeating: 0x11,
            count: 32
        )

        let certificateFingerprint = Data(
            repeating: 0x22,
            count: 32
        )

        let replacementFingerprint = Data(
            repeating: 0x33,
            count: 32
        )

        let record = IdentityProvisioningRecord(
            version: 1,
            role: .host,
            publicKeyFingerprint: keyFingerprint,
            certificateFingerprint: certificateFingerprint,
            provisionedAt: Date()
        )

        try IdentityContinuity.verify(
            record: record,
            role: .host,
            publicKeyFingerprint: keyFingerprint,
            certificateFingerprint: certificateFingerprint
        )

        print("[TrustTest] Original identity accepted: PASS")

        do {
            try IdentityContinuity.verify(
                record: record,
                role: .host,
                publicKeyFingerprint: replacementFingerprint,
                certificateFingerprint: certificateFingerprint
            )

            throw TestError.unexpectedAcceptance(
                "Replacement key"
            )
        } catch IdentityContinuityError.publicKeyChanged {
            print("[TrustTest] Replacement key rejected: PASS")
        }

        do {
            try IdentityContinuity.verify(
                record: record,
                role: .host,
                publicKeyFingerprint: keyFingerprint,
                certificateFingerprint: replacementFingerprint
            )

            throw TestError.unexpectedAcceptance(
                "Replacement certificate"
            )
        } catch IdentityContinuityError.certificateChanged {
            print("[TrustTest] Replacement certificate rejected: PASS")
        }

        do {
            try IdentityContinuity.verify(
                record: record,
                role: .client,
                publicKeyFingerprint: keyFingerprint,
                certificateFingerprint: certificateFingerprint
            )

            throw TestError.unexpectedAcceptance(
                "Incorrect identity role"
            )
        } catch IdentityContinuityError.roleMismatch {
            print("[TrustTest] Identity role mismatch rejected: PASS")
        }
    }

    private static func makeHostCard(
        host: String? = "192.168.1.10",
        port: UInt16? = 49321
    ) -> PairingCard {
        PairingCard(
            version: 1,
            deviceID: UUID(),
            deviceName: "Test Nearling",
            role: .host,
            certificateFingerprint: Data(
                repeating: 0x22,
                count: 32
            ),
            host: host,
            port: port
        )
    }

    private static func testTrustedDeviceBinding() throws {
        let localFingerprint = Data(
            repeating: 0x11,
            count: 32
        )

        let device = TrustedDevice(
            card: makeHostCard(),
            localCertificateFingerprint: localFingerprint,
            pairingRequestID: UUID(),
            pairedAt: Date(),
            savedGrant: [.videoStreaming]
        )

        try device.validate(
            localRole: .client,
            localFingerprint: localFingerprint
        )

        print("[TrustTest] Valid trusted device accepted: PASS")

        do {
            try device.validate(
                localRole: .client,
                localFingerprint: Data(
                    repeating: 0x33,
                    count: 32
                )
            )

            throw TestError.unexpectedAcceptance(
                "Trust transferred to new identity"
            )
        } catch TrustedDeviceError.localIdentityMismatch {
            print("[TrustTest] Trust transfer rejected: PASS")
        }

        do {
            try device.validate(
                localRole: .host,
                localFingerprint: localFingerprint
            )

            throw TestError.unexpectedAcceptance(
                "Same-role trusted device"
            )
        } catch TrustedDeviceError.invalidPeerRole {
            print("[TrustTest] Same-role device rejected: PASS")
        }
    }

    private static func testPairingCards() throws {
        try makeHostCard().validate()

        print("[TrustTest] Valid host card: PASS")

        let invalidCards: [(String, PairingCard)] = [
            (
                "Missing host address",
                makeHostCard(host: nil)
            ),
            (
                "Empty host address",
                makeHostCard(host: "")
            ),
            (
                "Missing port",
                makeHostCard(port: nil)
            ),
            (
                "Zero port",
                makeHostCard(port: 0)
            ),
        ]

        for (name, card) in invalidCards {
            do {
                try card.validate()

                throw TestError.unexpectedAcceptance(name)
            } catch PairingCardError.invalidEndpoint {
                print("[TrustTest] \(name) rejected: PASS")
            }
        }

        let invalidClient = PairingCard(
            version: 1,
            deviceID: UUID(),
            deviceName: "Test Client",
            role: .client,
            certificateFingerprint: Data(
                repeating: 0x33,
                count: 32
            ),
            host: "192.168.1.20",
            port: 49321
        )

        do {
            try invalidClient.validate()

            throw TestError.unexpectedAcceptance(
                "Client endpoint"
            )
        } catch PairingCardError.invalidEndpoint {
            print("[TrustTest] Client endpoint rejected: PASS")
        }
    }

    private static func testPairingInvitations() throws {
        let manager = PairingInvitationManager()

        let invitation = try manager.create(
            hostCard: makeHostCard()
        )

        try invitation.validate()

        print("[TrustTest] Valid invitation: PASS")

        let incorrectIDAccepted = manager.consume(
            invitationID: UUID(),
            secret: invitation.secret
        )

        #expect(!incorrectIDAccepted)

        print("[TrustTest] Incorrect invitation ID rejected: PASS")

        var wrongSecret = invitation.secret
        wrongSecret[wrongSecret.startIndex] ^= 0xFF

        let incorrectSecretAccepted = manager.consume(
            invitationID: invitation.invitationID,
            secret: wrongSecret
        )

        #expect(!incorrectSecretAccepted)

        print("[TrustTest] Incorrect secret rejected: PASS")

        #expect(
            manager.activeInvitation == invitation
        )

        print("[TrustTest] Invalid attempts preserve invitation: PASS")

        let consumed = manager.consume(
            invitationID: invitation.invitationID,
            secret: invitation.secret
        )

        #expect(consumed)
        #expect(manager.activeInvitation == nil)

        print("[TrustTest] Valid invitation consumed: PASS")

        let replayAccepted = manager.consume(
            invitationID: invitation.invitationID,
            secret: invitation.secret
        )

        #expect(!replayAccepted)

        print("[TrustTest] Invitation replay rejected: PASS")

        let oldInvitation = try manager.create(
            hostCard: makeHostCard()
        )

        let newInvitation = try manager.create(
            hostCard: makeHostCard()
        )

        #expect(
            !manager.consume(
                invitationID: oldInvitation.invitationID,
                secret: oldInvitation.secret
            )
        )

        #expect(
            manager.activeInvitation == newInvitation
        )

        print("[TrustTest] Superseded invitation rejected: PASS")

        let expiredInvitation = PairingInvitation(
            version: 1,
            invitationID: UUID(),
            hostCard: makeHostCard(),
            pairingPort: 49322,
            secret: Data(repeating: 0x44, count: 32),
            expiresAt: Date().addingTimeInterval(-1)
        )

        do {
            try expiredInvitation.validate()

            throw TestError.unexpectedAcceptance(
                "Expired invitation"
            )
        } catch PairingInvitationError.expired {
            print("[TrustTest] Expired invitation rejected: PASS")
        }
    }
}
