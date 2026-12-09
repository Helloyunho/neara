//
//  BonjourTXTTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct BonjourTXTTest {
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

            print("[BonjourTXT] PASS:", description)
        }

        // MARK: - Build and parse round-trip

        var fingerprint = Data([
            0x01, 0x23, 0x45, 0x67,
            0x89, 0xAB, 0xCD, 0xEF,
        ])
        fingerprint.append(Data(repeating: 0x42, count: 24))

        guard
            let built = NearaServiceTXT(
                fingerprint: fingerprint,
                protocolVersion: 2
            )
        else {
            throw TestError.failed("Failed to build valid TXT")
        }

        try check(
            built.fingerprintPrefixHex == "0123456789abcdef",
            "Prefix hex uses first 8 bytes lowercase"
        )

        try check(
            built.dictionary == [
                "fp": "0123456789abcdef",
                "v": "2",
            ],
            "TXT dictionary keys and values match spec"
        )

        let parsed = NearaServiceTXT(dictionary: built.dictionary)

        try check(
            parsed == built,
            "Build and parse round-trip matches"
        )

        try check(
            parsed?.matches(fingerprint: fingerprint) == true,
            "Parsed TXT matches original fingerprint"
        )

        // Uppercase hex normalizes and matches.

        let uppercase = NearaServiceTXT(dictionary: [
            "fp": "0123456789ABCDEF",
            "v": "2",
        ])

        try check(
            uppercase == built && uppercase?.matches(fingerprint: fingerprint) == true,
            "Uppercase hex normalizes and matches"
        )

        // MARK: - Mismatch and short fingerprints

        var differentFingerprint = fingerprint
        differentFingerprint[7] ^= 0xFF

        try check(
            built.matches(fingerprint: differentFingerprint) == false,
            "Different prefix does not match"
        )

        try check(
            built.matches(fingerprint: Data([0x01, 0x23])) == false,
            "Short fingerprint does not match"
        )

        try check(
            NearaServiceTXT(
                fingerprint: Data(repeating: 0x01, count: 7)
            ) == nil,
            "Fingerprint shorter than 8 bytes rejected"
        )

        // MARK: - Malformed hex

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "zzzzzzzzzzzzzzzz",
                "v": "2",
            ]) == nil,
            "Non-hex characters rejected"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "0123456789abcd",
                "v": "2",
            ]) == nil,
            "Short hex prefix rejected"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "0123456789abcdef00",
                "v": "2",
            ]) == nil,
            "Long hex prefix rejected"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "",
                "v": "2",
            ]) == nil,
            "Empty hex prefix rejected"
        )

        // MARK: - Missing or invalid keys

        try check(
            NearaServiceTXT(dictionary: ["v": "2"]) == nil,
            "Missing fp key rejected"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "0123456789abcdef"
            ]) == nil,
            "Missing v key rejected"
        )

        try check(
            NearaServiceTXT(dictionary: [:]) == nil,
            "Empty dictionary rejected"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "0123456789abcdef",
                "v": "abc",
            ]) == nil,
            "Non-numeric protocol version rejected"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "0123456789abcdef",
                "v": "256",
            ]) == nil,
            "Out-of-range protocol version rejected"
        )

        // MARK: - Doorbell port ("d") key

        try check(
            built.doorbellPort == nil,
            "TXT built without doorbellPort leaves doorbellPort nil"
        )

        guard
            let withDoorbell = NearaServiceTXT(
                fingerprint: fingerprint,
                protocolVersion: 3,
                doorbellPort: 49323
            )
        else {
            throw TestError.failed(
                "Failed to build valid TXT with doorbell port"
            )
        }

        try check(
            withDoorbell.dictionary == [
                "fp": "0123456789abcdef",
                "v": "3",
                "d": "49323",
            ],
            "TXT dictionary includes d key when doorbellPort is set"
        )

        let parsedDoorbell = NearaServiceTXT(
            dictionary: withDoorbell.dictionary
        )

        try check(
            parsedDoorbell == withDoorbell && parsedDoorbell?.doorbellPort == 49323,
            "Doorbell port round-trips through build and parse"
        )

        try check(
            NearaServiceTXT(
                fingerprint: fingerprint,
                protocolVersion: 3,
                doorbellPort: 0
            ) == nil,
            "Zero doorbell port rejected on build"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "0123456789abcdef",
                "v": "3",
                "d": "0",
            ]) == nil,
            "Zero doorbell port rejected on parse"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "0123456789abcdef",
                "v": "3",
                "d": "abc",
            ]) == nil,
            "Non-numeric doorbell port rejected"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "0123456789abcdef",
                "v": "3",
                "d": "70000",
            ]) == nil,
            "Out-of-range doorbell port rejected"
        )

        try check(
            NearaServiceTXT(dictionary: [
                "fp": "0123456789abcdef",
                "v": "3",
                "d": "",
            ]) == nil,
            "Empty doorbell port rejected"
        )

        print("[BonjourTXT] ALL CHECKS PASSED")
    }
}
