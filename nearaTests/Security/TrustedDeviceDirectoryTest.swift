//
//  TrustedDeviceDirectoryTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct TrustedDeviceDirectoryTest {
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

            print("[TrustedDeviceDirectory] PASS:", description)
        }

        let localFingerprint = Data(repeating: 0x11, count: 32)

        func makeFingerprint(_ index: UInt8) -> Data {
            var data = Data(repeating: 0xA0, count: 31)
            data.append(index)
            return data
        }

        func makeDevice(
            index: UInt8,
            name: String = "Test iPad",
            pairedAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
            savedGrant: SessionCapabilities = .all,
            manualEndpoint: ManualEndpoint? = nil,
            preferences: DevicePreferences = .default
        ) -> TrustedDevice {
            let card = PairingCard(
                version: 1,
                deviceID: UUID(),
                deviceName: name,
                role: .client,
                certificateFingerprint: makeFingerprint(index),
                host: nil,
                port: nil
            )

            return TrustedDevice(
                version: 2,
                card: card,
                localCertificateFingerprint: localFingerprint,
                pairingRequestID: UUID(),
                pairedAt: pairedAt,
                savedGrant: savedGrant,
                manualEndpoint: manualEndpoint,
                preferences: preferences
            )
        }

        // MARK: - upsertReplacesSameFingerprint

        var directory = TrustedDeviceDirectory()
        let first = makeDevice(
            index: 1,
            name: "First Name",
            pairedAt: Date(timeIntervalSince1970: 100),
            savedGrant: [.videoStreaming]
        )
        let replacement = makeDevice(
            index: 1,
            name: "Updated Name",
            pairedAt: Date(timeIntervalSince1970: 200),
            savedGrant: [.videoStreaming, .audioStreaming]
        )

        try directory.upsert(first)
        try directory.upsert(replacement)

        try check(
            directory.devices.count == 1 && directory.devices[0] == replacement,
            "upsertReplacesSameFingerprint replaces existing device"
        )

        // MARK: - lookupByFingerprint

        try check(
            directory.device(fingerprint: replacement.fingerprint) == replacement
                && directory.device(fingerprint: makeFingerprint(99)) == nil,
            "lookupByFingerprint finds matching device and returns nil for unknown"
        )

        // MARK: - orderedByPairedAt

        let earliest = makeDevice(
            index: 2,
            name: "Earliest",
            pairedAt: Date(timeIntervalSince1970: 50)
        )
        let middle = makeDevice(
            index: 3,
            name: "Middle",
            pairedAt: Date(timeIntervalSince1970: 150)
        )
        let latest = makeDevice(
            index: 4,
            name: "Latest",
            pairedAt: Date(timeIntervalSince1970: 300)
        )

        var orderedDir = TrustedDeviceDirectory()
        try orderedDir.upsert(latest)
        try orderedDir.upsert(earliest)
        try orderedDir.upsert(middle)

        try check(
            orderedDir.devices.map(\.fingerprint) == [
                earliest.fingerprint,
                middle.fingerprint,
                latest.fingerprint,
            ],
            "orderedByPairedAt keeps devices sorted by pairedAt"
        )

        // MARK: - removeDeletes

        orderedDir.remove(fingerprint: middle.fingerprint)

        try check(
            orderedDir.devices.count == 2
                && orderedDir.device(fingerprint: middle.fingerprint) == nil
                && orderedDir.device(fingerprint: earliest.fingerprint) != nil
                && orderedDir.device(fingerprint: latest.fingerprint) != nil,
            "removeDeletes removes matching device only"
        )

        // MARK: - rejectsVideoLessGrant

        do {
            try orderedDir.updateSavedGrant(
                [.touchInput],
                fingerprint: earliest.fingerprint
            )
            throw TestError.failed(
                "Video-less saved grant should have thrown"
            )
        } catch SessionAuthorizationError.invalidCapabilityCombination {
            try check(
                orderedDir.device(
                    fingerprint: earliest.fingerprint
                )?.savedGrant == .all,
                "rejectsVideoLessGrant throws invalidCapabilityCombination and preserves grant"
            )
        }

        try orderedDir.updateSavedGrant(
            [.videoStreaming, .touchInput],
            fingerprint: earliest.fingerprint
        )
        try check(
            orderedDir.device(
                fingerprint: earliest.fingerprint
            )?.savedGrant == [.videoStreaming, .touchInput],
            "updateSavedGrant updates valid capability set"
        )

        var customPreferences = DevicePreferences.default
        customPreferences.displayScale = .moreSpace
        customPreferences.frameRate = .fps120
        customPreferences.bitrate = .fixed(megabitsPerSecond: 35)
        customPreferences.audioEnabled = false
        customPreferences.showTouchCursor = true

        orderedDir.updatePreferences(
            customPreferences,
            fingerprint: earliest.fingerprint
        )
        try check(
            orderedDir.device(
                fingerprint: earliest.fingerprint
            )?.preferences == customPreferences,
            "updatePreferences updates stored device preferences"
        )

        // MARK: - capAt32

        var fullDirectory = TrustedDeviceDirectory()
        for idx in UInt8(0)..<UInt8(32) {
            try fullDirectory.upsert(
                makeDevice(
                    index: idx,
                    pairedAt: Date(timeIntervalSince1970: Double(idx))
                )
            )
        }

        try check(
            fullDirectory.devices.count == 32,
            "Accepts up to 32 distinct devices"
        )

        // Replacing an existing device at capacity must succeed.
        let updatedAtCap = makeDevice(
            index: 0,
            name: "Updated Zero",
            pairedAt: Date(timeIntervalSince1970: 500)
        )
        try fullDirectory.upsert(updatedAtCap)
        try check(
            fullDirectory.devices.count == 32
                && fullDirectory.device(fingerprint: makeFingerprint(0)) == updatedAtCap,
            "Replacing an existing device at capacity 32 succeeds"
        )

        do {
            try fullDirectory.upsert(
                makeDevice(
                    index: 32,
                    pairedAt: Date(timeIntervalSince1970: 600)
                )
            )
            throw TestError.failed(
                "33rd distinct device should have thrown"
            )
        } catch TrustedDeviceError.recordTooLarge {
            try check(
                fullDirectory.devices.count == 32,
                "capAt32 rejects 33rd distinct upsert with recordTooLarge"
            )
        }

        // MARK: - codableRoundTrip

        let roundTripDevice = makeDevice(
            index: 7,
            name: "Studio iPad",
            pairedAt: Date(timeIntervalSince1970: 1_700_001_000),
            savedGrant: [.videoStreaming, .keyboardInput],
            manualEndpoint: ManualEndpoint(
                host: "10.0.0.42",
                port: 49321
            ),
            preferences: customPreferences
        )

        let encoded = try JSONEncoder().encode(roundTripDevice)
        let decoded = try JSONDecoder().decode(
            TrustedDevice.self,
            from: encoded
        )

        try check(
            decoded == roundTripDevice,
            "codableRoundTrip preserves all TrustedDevice fields"
        )

        print("[TrustedDeviceDirectory] ALL CHECKS PASSED")
    }
}
