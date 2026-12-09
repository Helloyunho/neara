//
//  FriendlyStatusTest.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct FriendlyStatusTest {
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

            print("[FriendlyStatus] PASS:", description)
        }

        let busyNamed = FriendlyStatus.make(
            .busy(deviceName: "Someone's iPad"),
            raw: "busy:Someone's iPad"
        )
        try check(
            busyNamed.title == "In use by Someone's iPad"
                && busyNamed.message
                    == "Someone else is using this Mac right now. Try again when they're done."
                && busyNamed.rawDetail == "busy:Someone's iPad",
            "busy with device name"
        )

        let busyUnnamed = FriendlyStatus.make(
            .busy(deviceName: nil),
            raw: "busy:nil"
        )
        try check(
            busyUnnamed.title == "This Mac is busy"
                && busyUnnamed.message
                    == "Someone else is using this Mac right now. Try again when they're done."
                && busyUnnamed.rawDetail == "busy:nil",
            "busy without device name"
        )

        let denied = FriendlyStatus.make(
            .denied,
            raw: "denied by host"
        )
        try check(
            denied.title == "Your Mac said no"
                && denied.message == "Ask whoever is at the Mac to allow it, then try again."
                && denied.rawDetail == "denied by host",
            "denied"
        )

        let unreachable = FriendlyStatus.make(
            .unreachable(macName: "Studio Mac"),
            raw: "ETIMEDOUT"
        )
        try check(
            unreachable.title == "Can't reach Studio Mac"
                && unreachable.message
                    == "Make sure neara is open on your Mac and both devices are on the same network."
                && unreachable.rawDetail == "ETIMEDOUT",
            "unreachable"
        )

        let versionMismatch = FriendlyStatus.make(
            .versionMismatch(peer: 3, local: 2),
            raw: "proto peer=3 local=2"
        )
        try check(
            versionMismatch.title == "Update needed"
                && versionMismatch.message
                    == "This Mac runs a different version of neara (protocol v3, this device v2). Update both apps."
                && versionMismatch.rawDetail == "proto peer=3 local=2",
            "versionMismatch"
        )

        let pairingCodeUnavailable = FriendlyStatus.make(
            .pairingCodeUnavailable(reason: "Try again in a moment."),
            raw: "rate_limited"
        )
        try check(
            pairingCodeUnavailable.title == "Your Mac can't show a code right now"
                && pairingCodeUnavailable.message == "Try again in a moment."
                && pairingCodeUnavailable.rawDetail == "rate_limited",
            "pairingCodeUnavailable"
        )

        let identityFailed = FriendlyStatus.make(
            .identityFailed,
            raw: "keychain err -25300"
        )
        try check(
            identityFailed.title == "neara couldn't set up its secure identity"
                && identityFailed.message
                    == "Try again. If it keeps happening, restart the app."
                && identityFailed.rawDetail == "keychain err -25300",
            "identityFailed"
        )

        let screenRecordingMissing = FriendlyStatus.make(
            .screenRecordingMissing,
            raw: "screen_recording_missing"
        )
        try check(
            screenRecordingMissing.title == "Your Mac needs Screen Recording permission"
                && screenRecordingMissing.message
                    == "On your Mac, open neara's welcome window and turn on Screen Recording."
                && screenRecordingMissing.rawDetail == "screen_recording_missing",
            "screenRecordingMissing"
        )

        let permissionDeniedMidSession = FriendlyStatus.make(
            .permissionDeniedMidSession,
            raw: "escalation_denied"
        )
        try check(
            permissionDeniedMidSession.title == "Permission not changed"
                && permissionDeniedMidSession.message
                    == "Your Mac kept the current permissions."
                && permissionDeniedMidSession.rawDetail == "escalation_denied",
            "permissionDeniedMidSession"
        )

        let connectionLost = FriendlyStatus.make(
            .connectionLost(macName: "MacBook Pro"),
            raw: "ECONNRESET"
        )
        try check(
            connectionLost.title == "Lost connection to MacBook Pro"
                && connectionLost.message == "Check the network, then tap to reconnect."
                && connectionLost.rawDetail == "ECONNRESET",
            "connectionLost"
        )

        let other = FriendlyStatus.make(
            .other(raw: "internal error"),
            raw: "unexpected_eof"
        )
        try check(
            other.title == "Something went wrong"
                && other.message == "Turn on connection details in Settings to see more."
                && other.rawDetail == "unexpected_eof",
            "other"
        )

        print("[FriendlyStatus] ALL CHECKS PASSED")
    }
}
