//
//  HomeMacListTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct HomeMacListTest {
    enum TestError: Error {
        case failed(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        func check(
            _ condition: Bool,
            _ description: String
        ) throws {
            guard condition else {
                throw TestError.failed(description)
            }

            print("[HomeMacList] PASS:", description)
        }

        let localFingerprint = Data(repeating: 0x11, count: 32)

        func makeFingerprint(_ leadByte: UInt8) -> Data {
            var bytes = [UInt8](repeating: leadByte, count: 8)
            bytes.append(contentsOf: [UInt8](repeating: 0x5A, count: 24))
            return Data(bytes)
        }

        func prefixHex(for fingerprint: Data) -> String {
            fingerprint
                .prefix(NearaServiceTXT.fingerprintPrefixByteCount)
                .map { String(format: "%02x", $0) }
                .joined()
        }

        func makeTrustedMac(
            leadByte: UInt8,
            name: String,
            host: String = "10.0.0.10",
            port: UInt16 = 49321,
            manualEndpoint: ManualEndpoint? = nil
        ) -> TrustedDevice {
            let card = PairingCard(
                version: 1,
                deviceID: UUID(),
                deviceName: name,
                role: .host,
                certificateFingerprint: makeFingerprint(leadByte),
                host: host,
                port: port
            )

            return TrustedDevice(
                version: TrustedDevice.currentVersion,
                card: card,
                localCertificateFingerprint: localFingerprint,
                pairingRequestID: UUID(),
                pairedAt: Date(timeIntervalSince1970: 1_700_000_000),
                savedGrant: .all,
                manualEndpoint: manualEndpoint
            )
        }

        // MARK: - pairedFirstSortedByName

        do {
            let zeta = makeTrustedMac(
                leadByte: 0x01,
                name: "Zeta Mac",
                host: "10.0.0.1"
            )
            let alpha = makeTrustedMac(
                leadByte: 0x02,
                name: "Alpha Mac",
                host: "10.0.0.2"
            )
            let mid = makeTrustedMac(
                leadByte: 0x03,
                name: "beta Mac",
                host: "10.0.0.3"
            )

            let nearbyUnpaired = NearbyMac(
                serviceName: "AAA Nearby",
                fingerprintPrefixHex: "deadbeefcafebabe",
                canRing: true
            )
            let manualUnpaired = ManualMac(
                id: UUID(),
                label: "AAA Manual",
                host: "10.0.0.99",
                port: 49321
            )

            let entries = HomeMacList.build(
                trusted: [zeta, alpha, mid],
                nearby: [nearbyUnpaired],
                manual: [manualUnpaired]
            )

            let pairedNames = entries.prefix(3).map(\.name)
            let kindsMatch =
                entries.count == 5 && entries[0].kind == .paired(fingerprint: alpha.fingerprint)
                && entries[1].kind == .paired(fingerprint: mid.fingerprint)
                && entries[2].kind == .paired(fingerprint: zeta.fingerprint)
                && entries[3].kind == .nearbyUnpaired(serviceName: "AAA Nearby")
                && entries[4].kind == .manualUnpaired(id: manualUnpaired.id)

            try check(
                pairedNames == ["Alpha Mac", "beta Mac", "Zeta Mac"] && kindsMatch,
                "pairedFirstSortedByName"
            )
        }

        // MARK: - nearbyMarksPairedAsNearby

        do {
            let nearMac = makeTrustedMac(
                leadByte: 0xAA,
                name: "Desk Mac",
                host: "10.0.0.11"
            )
            let farMac = makeTrustedMac(
                leadByte: 0xBB,
                name: "Office Mac",
                host: "10.0.0.12"
            )

            let nearby = NearbyMac(
                serviceName: "Desk Mac",
                fingerprintPrefixHex: prefixHex(for: nearMac.fingerprint).uppercased(),
                canRing: true
            )

            let entries = HomeMacList.build(
                trusted: [nearMac, farMac],
                nearby: [nearby],
                manual: []
            )

            let deskEntry = entries.first { $0.name == "Desk Mac" }
            let officeEntry = entries.first { $0.name == "Office Mac" }

            try check(
                entries.count == 2 && deskEntry?.isNearby == true
                    && officeEntry?.isNearby == false,
                "nearbyMarksPairedAsNearby"
            )
        }

        // MARK: - nearbyUnpairedExcludesTrustedPrefix

        do {
            let paired = makeTrustedMac(
                leadByte: 0xCC,
                name: "Studio Mac",
                host: "10.0.0.20"
            )

            let matchingNearby = NearbyMac(
                serviceName: "Studio Mac",
                fingerprintPrefixHex: prefixHex(for: paired.fingerprint),
                canRing: true
            )
            let strangerNearby = NearbyMac(
                serviceName: "Guest MacBook",
                fingerprintPrefixHex: "0123456789abcdef",
                canRing: true
            )

            let entries = HomeMacList.build(
                trusted: [paired],
                nearby: [matchingNearby, strangerNearby],
                manual: []
            )

            let unpairedNearbyEntries = entries.filter {
                if case .nearbyUnpaired = $0.kind {
                    return true
                }
                return false
            }

            try check(
                entries.count == 2 && unpairedNearbyEntries.count == 1
                    && unpairedNearbyEntries[0].kind
                        == .nearbyUnpaired(
                            serviceName: "Guest MacBook"
                        )
                    && unpairedNearbyEntries[0].isNearby,
                "nearbyUnpairedExcludesTrustedPrefix"
            )
        }

        // MARK: - manualHiddenWhenMatchesTrusted

        do {
            let trustedWithManual = makeTrustedMac(
                leadByte: 0xD1,
                name: "Lab Mac",
                host: "192.168.1.10",
                port: 49321,
                manualEndpoint: ManualEndpoint(
                    host: "lab.example.local",
                    port: 50001
                )
            )

            let matchesManualEndpoint = ManualMac(
                id: UUID(),
                label: "Duplicate Manual Endpoint",
                host: "LAB.EXAMPLE.LOCAL",
                port: 50001
            )
            let matchesCardEndpoint = ManualMac(
                id: UUID(),
                label: "Duplicate Card Endpoint",
                host: "192.168.1.10",
                port: 49321
            )
            let distinctManual = ManualMac(
                id: UUID(),
                label: "Different Port",
                host: "192.168.1.10",
                port: 49322
            )

            let entries = HomeMacList.build(
                trusted: [trustedWithManual],
                nearby: [],
                manual: [
                    matchesManualEndpoint,
                    matchesCardEndpoint,
                    distinctManual,
                ]
            )

            let manualEntries = entries.filter {
                if case .manualUnpaired = $0.kind {
                    return true
                }
                return false
            }

            try check(
                entries.count == 2 && manualEntries.count == 1
                    && manualEntries[0].kind
                        == .manualUnpaired(
                            id: distinctManual.id
                        )
                    && manualEntries[0].addressText == "192.168.1.10:49322",
                "manualHiddenWhenMatchesTrusted"
            )
        }

        // MARK: - manualValidation

        do {
            let emptyHost = ManualMac.validated(
                label: "Home",
                host: "   ",
                port: ""
            )
            let spaceHost = ManualMac.validated(
                label: "Home",
                host: "a b",
                port: "49321"
            )
            let zeroPort = ManualMac.validated(
                label: "Home",
                host: "10.0.0.5",
                port: "0"
            )
            let highPort = ManualMac.validated(
                label: "Home",
                host: "10.0.0.5",
                port: "70000"
            )
            let alphaPort = ManualMac.validated(
                label: "Home",
                host: "10.0.0.5",
                port: "abc"
            )
            let defaultsResult = ManualMac.validated(
                label: "  ",
                host: " 10.0.0.5 ",
                port: ""
            )
            let customResult = ManualMac.validated(
                label: " Studio ",
                host: "mac.local",
                port: "50123"
            )

            let allInvalidFailed: Bool
            if case .failure = emptyHost,
                case .failure = spaceHost,
                case .failure = zeroPort,
                case .failure = highPort,
                case .failure = alphaPort
            {
                allInvalidFailed = true
            } else {
                allInvalidFailed = false
            }

            let defaultsValid: Bool
            if case .success(let mac) = defaultsResult {
                defaultsValid =
                    mac.host == "10.0.0.5" && mac.port == ManualMac.defaultPort
                    && mac.port == 42321
                    && mac.label == "10.0.0.5"
            } else {
                defaultsValid = false
            }

            let customValid: Bool
            if case .success(let mac) = customResult {
                customValid =
                    mac.host == "mac.local" && mac.port == 50123 && mac.label == "Studio"
            } else {
                customValid = false
            }

            try check(
                allInvalidFailed && defaultsValid && customValid,
                "manualValidation"
            )
        }

        print("[HomeMacList] ALL CHECKS PASSED")
    }
}
