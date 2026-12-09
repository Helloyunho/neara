//
//  HostLocalNamesTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct HostLocalNamesTest {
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

            print("[HostLocalNames] PASS:", description)
        }

        let name = HostLocalNames.computerName()
        try check(!name.isEmpty, "computer name is not empty")
        try check(
            name.utf8.count <= 128,
            "computer name fits a pairing card"
        )
        try check(
            name != "My MacBook",
            "computer name is not the old hard-coded one"
        )

        let host = HostLocalNames.localNetworkHost()
        try check(
            host.hasSuffix(".local"),
            "network host is a .local name (\(host))"
        )
        try check(
            !host.contains(where: \.isWhitespace),
            "network host has no whitespace"
        )

        let card = PairingCard(
            version: 1,
            deviceID: UUID(),
            deviceName: name,
            role: .host,
            certificateFingerprint: Data(repeating: 7, count: 32),
            host: host,
            port: 49321
        )
        try card.validate()
        try check(true, "host card with these names validates")
    }
}
