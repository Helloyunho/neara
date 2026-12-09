//
//  HostStatusTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct HostStatusTest {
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

            print("[HostStatus] PASS:", description)
        }

        // MARK: - Status symbolName and title

        let starting = HostStatus.starting
        try check(
            starting.symbolName == "display" && starting.title == "Starting...",
            "starting maps to display / Starting..."
        )

        let failed = HostStatus.failed("Port unavailable")
        try check(
            failed.symbolName == "exclamationmark.triangle"
                && failed.title == "Couldn't start: Port unavailable",
            "failed maps to exclamationmark.triangle / Couldn't start: <msg>"
        )

        let waiting = HostStatus.waiting
        try check(
            waiting.symbolName == "display" && waiting.title == "Waiting for your device",
            "waiting maps to display / Waiting for your device"
        )

        let pairing = HostStatus.pairing
        try check(
            pairing.symbolName == "qrcode" && pairing.title == "Pairing...",
            "pairing maps to qrcode / Pairing..."
        )

        let connected = HostStatus.connected(deviceName: "My iPad")
        try check(
            connected.symbolName == "display" && connected.title == "My iPad connected",
            "connected maps to display / <name> connected"
        )

        let inSession = HostStatus.inSession(
            deviceName: "My iPad",
            capabilities: [.videoStreaming, .touchInput],
            count: 1
        )
        try check(
            inSession.symbolName == "display.and.arrow.down"
                && inSession.title == "My iPad is using this Mac",
            "inSession(count: 1) maps to display.and.arrow.down / <name> is using this Mac"
        )

        let twoInSession = HostStatus.inSession(
            deviceName: "My iPad",
            capabilities: .all,
            count: 2
        )
        try check(
            twoInSession.symbolName == "display.and.arrow.down"
                && twoInSession.title == "2 devices are using this Mac",
            "inSession(count: 2) maps to display.and.arrow.down / 2 devices are using this Mac"
        )

        let fourInSession = HostStatus.inSession(
            deviceName: "My iPad",
            capabilities: .all,
            count: 4
        )
        try check(
            fourInSession.symbolName == "display.and.arrow.down"
                && fourInSession.title == "4 devices are using this Mac",
            "inSession(count: 4) maps to display.and.arrow.down / 4 devices are using this Mac"
        )

        // MARK: - Menu bar badge visibility

        let emptyBadge = HostMenuBarBadge(pendingApprovals: 0)
        try check(
            !emptyBadge.isVisible,
            "HostMenuBarBadge is invisible at 0"
        )

        let oneBadge = HostMenuBarBadge(pendingApprovals: 1)
        try check(
            oneBadge.isVisible,
            "HostMenuBarBadge is visible at 1"
        )

        print("[HostStatus] ALL CHECKS PASSED")
    }
}
