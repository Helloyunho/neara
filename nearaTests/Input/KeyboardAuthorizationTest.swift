//
//  KeyboardAuthorizationTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct KeyboardAuthorizationTest {
    private enum TestError: Error {
        case failed(String)
    }

    private static func check(
        _ condition: Bool,
        _ name: String
    ) throws {
        guard condition else {
            throw TestError.failed(name)
        }

        print("[KeyboardGate] PASS:", name)
    }

    private static func expectRejected(
        _ name: String,
        operation: () throws -> Void
    ) throws {
        do {
            try operation()
        } catch {
            print(
                "[KeyboardGate] PASS:",
                name,
                error
            )

            return
        }

        throw TestError.failed(name)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        let connectionID = UUID()
        let pairingRequestID = UUID()

        let original = StreamMessage(
            type: .keyboardInput,
            flags: [],
            sequenceNumber: 42,
            timestamp: 1000,
            payload: Data([0, 0x02, 1, 0x04])
        )

        // Test every valid grant combination.
        for mask: UInt8 in [1, 3, 5, 7, 9, 11, 13, 15] {
            var authorizer = SessionAuthorizer()

            try authorizer.activate(
                connectionID: connectionID,
                pairingRequestID: pairingRequestID
            )

            let request = SessionRequest(
                version: 1,
                requestID: UUID(),
                pairingRequestID: pairingRequestID,
                requestedCapabilities: .all
            )

            try authorizer.receive(
                request,
                on: connectionID
            )

            let capabilities = SessionCapabilities(
                rawValue: mask
            )

            let grant = try authorizer.approve(
                requestID: request.requestID,
                on: connectionID,
                capabilities: capabilities
            )

            let wrapped = StreamMessage(
                type: .keyboardInput,
                flags: [],
                sequenceNumber: 42,
                timestamp: 1000,
                payload: SessionPayload(
                    sessionID: grant.sessionID,
                    payload: original.payload
                ).serialize()
            )

            try expectRejected(
                "Mask \(mask): before GrantAck"
            ) {
                _ = try authorizer.authorizeIncoming(
                    wrapped,
                    on: connectionID
                )
            }

            try authorizer.acknowledgeGrant(
                grant,
                on: connectionID
            )

            let allowsKeyboard =
                capabilities.contains(.keyboardInput)

            try check(
                authorizer.permits(
                    .keyboardInput,
                    on: connectionID,
                    sessionID: grant.sessionID
                ) == allowsKeyboard,
                "Mask \(mask): keyboard permission"
            )

            try check(
                authorizer.permits(
                    .touchInput,
                    on: connectionID,
                    sessionID: grant.sessionID
                ) == capabilities.contains(.touchInput),
                "Mask \(mask): independent touch permission"
            )

            if allowsKeyboard {
                let outgoing =
                    try SessionMessageGate.wrapOutgoing(
                        original,
                        localRole: .client,
                        connectionID: connectionID,
                        authorizedConnectionID: connectionID,
                        grant: grant
                    )

                let decoded =
                    try authorizer.authorizeIncoming(
                        outgoing,
                        on: connectionID
                    )

                try check(
                    decoded == original,
                    "Mask \(mask): keyboard round-trip"
                )
            } else {
                try expectRejected(
                    "Mask \(mask): incoming keyboard denied"
                ) {
                    _ = try authorizer.authorizeIncoming(
                        wrapped,
                        on: connectionID
                    )
                }

                try expectRejected(
                    "Mask \(mask): outgoing keyboard denied"
                ) {
                    _ = try SessionMessageGate.wrapOutgoing(
                        original,
                        localRole: .client,
                        connectionID: connectionID,
                        authorizedConnectionID: connectionID,
                        grant: grant
                    )
                }
            }

            try authorizer.endSession(
                sessionID: grant.sessionID,
                on: connectionID
            )

            try expectRejected(
                "Mask \(mask): ended session denied"
            ) {
                _ = try authorizer.authorizeIncoming(
                    wrapped,
                    on: connectionID
                )
            }
        }

        // Test message-level restrictions.
        let grant = SessionGrant(
            version: 1,
            sessionID: UUID(),
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            grantedCapabilities: [
                .videoStreaming,
                .keyboardInput,
            ]
        )

        func wrap(
            _ message: StreamMessage,
            role: DeviceRole = .client,
            connection: UUID = connectionID
        ) throws -> StreamMessage {
            try SessionMessageGate.wrapOutgoing(
                message,
                localRole: role,
                connectionID: connection,
                authorizedConnectionID: connectionID,
                grant: grant
            )
        }

        func unwrap(
            _ message: StreamMessage,
            role: DeviceRole = .host
        ) throws -> StreamMessage {
            try SessionMessageGate.unwrapIncoming(
                message,
                localRole: role,
                connectionID: connectionID,
                authorizedConnectionID: connectionID,
                grant: grant
            )
        }

        try expectRejected("Host keyboard sending denied") {
            _ = try wrap(original, role: .host)
        }

        try expectRejected("Wrong connection denied") {
            _ = try wrap(original, connection: UUID())
        }

        let validWrapped = try wrap(original)

        try expectRejected("Client keyboard receiving denied") {
            _ = try unwrap(validWrapped, role: .client)
        }

        let wrongSession = StreamMessage(
            type: .keyboardInput,
            flags: [],
            sequenceNumber: 42,
            timestamp: 1000,
            payload: SessionPayload(
                sessionID: UUID(),
                payload: original.payload
            ).serialize()
        )

        try expectRejected("Wrong session denied") {
            _ = try unwrap(wrongSession)
        }

        let invalidPayloads: [Data] = [
            Data(),
            Data([0, 0]),
            Data([0, 0, 1]),
            Data([0, 0, 2, 4, 4]),
            Data([0, 0, 2, 5, 4]),
            Data([0, 0, 1, 0xE0]),
            Data([0, 0, 1, 0x66]),
            Data([0, 0, 0, 4]),
        ]

        for (index, payload) in invalidPayloads.enumerated() {
            let message = StreamMessage(
                type: .keyboardInput,
                flags: [],
                sequenceNumber: 0,
                timestamp: 0,
                payload: payload
            )

            try expectRejected(
                "Malformed outgoing snapshot \(index)"
            ) {
                _ = try wrap(message)
            }

            let wrapped = StreamMessage(
                type: .keyboardInput,
                flags: [],
                sequenceNumber: 0,
                timestamp: 0,
                payload: SessionPayload(
                    sessionID: grant.sessionID,
                    payload: payload
                ).serialize()
            )

            try expectRejected(
                "Malformed incoming snapshot \(index)"
            ) {
                _ = try unwrap(wrapped)
            }
        }

        let flagged = StreamMessage(
            type: .keyboardInput,
            flags: .keyframe,
            sequenceNumber: 0,
            timestamp: 0,
            payload: original.payload
        )

        try expectRejected("Keyboard keyframe flag denied") {
            _ = try wrap(flagged)
        }

        // Actual production framer tests.
        let minScoped = SessionPayload.headerSize + KeyboardInput.minimumPayloadSize
        let maxScoped = SessionPayload.headerSize + KeyboardInput.maximumPayloadSize
        for size in [minScoped - 1, maxScoped + 1] {
            let message = StreamMessage(
                type: .keyboardInput,
                flags: [],
                sequenceNumber: 0,
                timestamp: 0,
                payload: Data(
                    repeating: 0,
                    count: size
                )
            )

            try expectRejected(
                "Framer rejects scoped size \(size)"
            ) {
                // Header-only: reject without
                // waiting for the payload.
                _ = try StreamFramer().feed(
                    Data(message.serialize().prefix(24))
                )
            }
        }

        let release = StreamMessage(
            type: .keyboardInput,
            flags: [],
            sequenceNumber: 43,
            timestamp: 1001,
            payload: Data([0, 0, 0])
        )

        let wrappedRelease = try wrap(release)

        let releaseBytes = wrappedRelease.serialize()

        let expected = 24 + SessionPayload.headerSize + KeyboardInput.minimumPayloadSize
        try check(releaseBytes.count == expected, "Release-all packet size")

        let framer = StreamFramer()

        let first = try framer.feed(
            Data(releaseBytes.prefix(13))
        )

        try check(
            first.isEmpty,
            "Fragmented header buffered"
        )

        let second = try framer.feed(
            Data(releaseBytes.dropFirst(13))
        )

        try check(
            second == [wrappedRelease],
            "Fragmented keyboard packet reconstructed"
        )

        try framer.finish()

        let decodedRelease = try unwrap(
            wrappedRelease
        )

        try check(
            decodedRelease == release,
            "Release-all round-trip"
        )

        let truncatedFramer = StreamFramer()

        _ = try truncatedFramer.feed(
            Data(releaseBytes.dropLast())
        )

        try expectRejected("Truncated keyboard EOF") {
            try truncatedFramer.finish()
        }

        print("[KeyboardGate] ALL CHECKS PASSED")
    }
}
