//
//  PairingFramerSecurityTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct PairingFramerSecurityTest {
    enum TestError: Error {
        case failed(String)
    }

    private static func require(
        _ condition: Bool,
        _ description: String
    ) throws {
        guard condition else {
            throw TestError.failed(description)
        }
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        let payload = Data([
            0x11, 0x22, 0x33, 0x44,
        ])

        let message = PairingMessage(
            type: .response,
            payload: payload
        )

        guard let encoded = message.serialize()
        else {
            throw TestError.failed(
                "Unable to serialize test message"
            )
        }

        // 1. Valid standalone message

        let decoded =
            PairingMessage.deserialize(encoded)

        try require(
            decoded?.type == .response && decoded?.payload == payload,
            "Valid standalone message"
        )

        print("[PairingTest] PASS: valid message")

        // 2. Trailing bytes

        var trailing = encoded
        trailing.append(0xFF)

        try require(
            PairingMessage.deserialize(trailing) == nil,
            "Trailing bytes accepted"
        )

        print("[PairingTest] PASS: trailing bytes")

        // 3. Zero-length payload

        var empty = Data()

        empty.appendBE(PairingMessage.magic)
        empty.append(PairingMessage.version)
        empty.append(
            PairingMessageType.response.rawValue
        )
        empty.appendBE(UInt32(0))

        try require(
            PairingMessage.deserialize(empty) == nil,
            "Empty payload accepted"
        )

        print("[PairingTest] PASS: empty payload")

        // 4. Oversized payload

        var oversized = Data()

        oversized.appendBE(PairingMessage.magic)
        oversized.append(PairingMessage.version)
        oversized.append(
            PairingMessageType.response.rawValue
        )
        oversized.appendBE(UInt32(4097))
        oversized.append(
            Data(repeating: 0, count: 4097)
        )

        try require(
            PairingMessage.deserialize(oversized) == nil,
            "Oversized payload accepted"
        )

        print("[PairingTest] PASS: oversized payload")

        // 5. Every possible split boundary

        for split in 0...encoded.count {
            let framer = PairingFramer()

            let first = try framer.feed(
                Data(encoded.prefix(split))
            )

            let second = try framer.feed(
                Data(encoded.dropFirst(split))
            )

            let messages = first + second

            try require(
                messages.count == 1 && messages.first?.payload == payload && framer.isEmpty,
                "Fragmentation failed at \(split)"
            )

            try framer.finish()
        }

        print("[PairingTest] PASS: every split boundary")

        // 6. Byte-by-byte delivery

        let byteFramer = PairingFramer()
        var received: [PairingMessage] = []

        for byte in encoded {
            received += try byteFramer.feed(
                Data([byte])
            )
        }

        try require(
            received.count == 1 && received.first?.payload == payload,
            "Byte-by-byte delivery failed"
        )

        try byteFramer.finish()

        print("[PairingTest] PASS: byte-by-byte")

        // 7. Coalesced messages

        let coalescedFramer = PairingFramer()

        let coalesced = try coalescedFramer.feed(
            encoded + encoded
        )

        try require(
            coalesced.count == 2 && coalescedFramer.isEmpty,
            "Coalesced messages failed"
        )

        try coalescedFramer.finish()

        print("[PairingTest] PASS: coalescing")

        // 8. Every truncated nonempty prefix

        for length in 1..<encoded.count {
            let framer = PairingFramer()

            _ = try framer.feed(
                Data(encoded.prefix(length))
            )

            var rejected = false

            do {
                try framer.finish()

            } catch PairingFramerError.truncatedMessage {
                rejected = true
            }

            try require(
                rejected,
                "Truncated prefix accepted: \(length)"
            )
        }

        print("[PairingTest] PASS: truncated EOF")

        // 9. Oversized header rejected immediately

        let oversizedHeaderFramer =
            PairingFramer()

        var rejectedOversizedHeader = false

        do {
            _ = try oversizedHeaderFramer.feed(
                Data(
                    oversized.prefix(
                        PairingMessage.headerSize
                    )
                )
            )

        } catch PairingFramerError.payloadTooLarge {
            rejectedOversizedHeader = true
        }

        try require(
            rejectedOversizedHeader,
            "Oversized header was not rejected"
        )

        print("[PairingTest] PASS: early length validation")

        print("[PairingTest] ALL TESTS PASSED")
    }
}
