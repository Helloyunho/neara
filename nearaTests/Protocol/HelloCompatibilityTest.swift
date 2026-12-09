//
//  HelloCompatibilityTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct HelloCompatibilityTest {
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

            print("[HelloCompatibility] PASS:", description)
        }

        // MARK: - StreamFramer version classification

        let validBytes = StreamMessage(
            type: .diagnostic,
            flags: [],
            sequenceNumber: 1,
            timestamp: 0,
            payload: Data("hello".utf8)
        ).serialize()

        var v2Bytes = validBytes
        v2Bytes[4] = 2

        do {
            let framer = StreamFramer()
            _ = try framer.feed(v2Bytes)
            throw TestError.failed("v2 header should be rejected")
        } catch StreamFramerError.unsupportedProtocolVersion(let peer) {
            try check(
                peer == 2,
                "v2 header classified as unsupportedProtocolVersion(peer: 2)"
            )
        }

        var v8Bytes = validBytes
        v8Bytes[4] = 8

        do {
            let framer = StreamFramer()
            _ = try framer.feed(v8Bytes)
            throw TestError.failed("v8 header should be rejected")
        } catch StreamFramerError.unsupportedProtocolVersion(let peer) {
            try check(
                peer == 8,
                "v8 header classified as unsupportedProtocolVersion(peer: 8)"
            )
        }

        var badMagicBytes = validBytes
        badMagicBytes[0] = 0x00
        badMagicBytes[4] = 6

        do {
            let framer = StreamFramer()
            _ = try framer.feed(badMagicBytes)
            throw TestError.failed("bad magic should be rejected")
        } catch StreamFramerError.invalidHeader {
            try check(
                true,
                "Bad magic still classified as invalidHeader"
            )
        }

        let clientMessage = NearaTransportError.versionMismatchMessage(
            peerVersion: 4,
            localVersion: 3,
            localRole: .client
        )
        try check(
            clientMessage.contains("protocol v4") && clientMessage.contains("this device v3"),
            "Client version mismatch message formats versions"
        )

        let hostMessage = NearaTransportError.versionMismatchMessage(
            peerVersion: 2,
            localVersion: 3,
            localRole: .host
        )
        try check(
            hostMessage.contains("protocol v2") && hostMessage.contains("this Mac v3"),
            "Host version mismatch message formats versions"
        )

        // MARK: - ReconnectHandshake backward compatibility

        let pairingID = UUID()
        let nonce = Data(repeating: 0xAA, count: 32)
        let hostFP = Data(repeating: 0x11, count: 32)
        let clientFP = Data(repeating: 0x22, count: 32)

        let legacyObject: [String: Any] = [
            "version": 1,
            "pairingRequestID": pairingID.uuidString,
            "connectionNonce": nonce.base64EncodedString(),
            "hostFingerprint": hostFP.base64EncodedString(),
            "clientFingerprint": clientFP.base64EncodedString(),
        ]

        let legacyJSON = try JSONSerialization.data(
            withJSONObject: legacyObject
        )

        let decodedLegacy = try ReconnectHandshake.decode(
            legacyJSON
        )

        try check(
            decodedLegacy.version == 1 && decodedLegacy.pairingRequestID == pairingID
                && decodedLegacy.connectionNonce == nonce
                && decodedLegacy.hostFingerprint == hostFP
                && decodedLegacy.clientFingerprint == clientFP
                && decodedLegacy.buildInfo == nil,
            "Legacy handshake JSON without buildInfo decodes"
        )

        // MARK: - ReconnectHandshake with NearaBuildInfo round-trip

        let buildInfo = NearaBuildInfo(
            appVersion: "1.0",
            build: "5",
            protocolVersion: StreamMessage.protocolVersion,
            features: ["video", "touch", "futureFeature"]
        )

        let modern = ReconnectHandshake(
            version: 1,
            pairingRequestID: pairingID,
            connectionNonce: nonce,
            hostFingerprint: hostFP,
            clientFingerprint: clientFP,
            buildInfo: buildInfo
        )

        let encodedModern = try JSONEncoder().encode(modern)
        let decodedModern = try ReconnectHandshake.decode(
            encodedModern
        )

        try check(
            decodedModern == modern,
            "Handshake with buildInfo round-trips"
        )

        try check(
            decodedModern.buildInfo?.supports("video") == true
                && decodedModern.buildInfo?.supports("audio") == false
                && decodedModern.buildInfo?.supports("keyboard") == false,
            "Feature queries reflect advertised features"
        )

        let ackWithHostInfo = ReconnectHandshake(
            version: 1,
            pairingRequestID: pairingID,
            connectionNonce: nonce,
            hostFingerprint: hostFP,
            clientFingerprint: clientFP,
            buildInfo: NearaBuildInfo(
                appVersion: "1.0",
                build: "9",
                protocolVersion: StreamMessage.protocolVersion,
                features: NearaBuildInfo.supportedFeatures
            )
        )

        try check(
            ackWithHostInfo.matchesIdentity(of: modern),
            "matchesIdentity accepts differing buildInfo"
        )

        let mismatchedNonce = ReconnectHandshake(
            version: 1,
            pairingRequestID: pairingID,
            connectionNonce: Data(repeating: 0xBB, count: 32),
            hostFingerprint: hostFP,
            clientFingerprint: clientFP,
            buildInfo: buildInfo
        )

        try check(
            !mismatchedNonce.matchesIdentity(of: modern),
            "matchesIdentity rejects differing nonce"
        )

        print("[HelloCompatibility] ALL CHECKS PASSED")
    }
}
