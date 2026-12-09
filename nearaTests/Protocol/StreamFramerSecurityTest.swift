//
//  StreamFramerSecurityTest.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct StreamFramerSecurityTest {
    private enum TestError: Error {
        case unexpectedAcceptance(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        try testValidMessage()
        try testEverySplitBoundary()
        try testByteByByte()
        try testCoalescedMessages()
        try testMalformedHeaders()
        try testPayloadLimits()
        try testSessionPayloadLimits()
        try testEndOfStream()
        try testBufferBoundary()

        print("[FramerTest] All framing tests passed")
    }

    private static func makeDiagnostic(
        payload: Data = Data("Hello, little Nearling!".utf8)
    ) -> Data {
        StreamMessage(
            type: .diagnostic,
            flags: [],
            sequenceNumber: 1,
            timestamp: 0,
            payload: payload
        ).serialize()
    }

    private static func testValidMessage() throws {
        let framer = StreamFramer()

        let payload = Data("Hello, little Nearling!".utf8)

        let bytes = makeDiagnostic(payload: payload)

        let messages = try framer.feed(bytes)

        #expect(messages.count == 1)
        #expect(messages[0].type == .diagnostic)
        #expect(messages[0].payload == payload)
        #expect(messages[0].sequenceNumber == 1)

        print("[FramerTest] Valid message: PASS")
    }

    private static func testEverySplitBoundary() throws {
        let payload = Data("Fragment me!".utf8)

        let bytes = makeDiagnostic(payload: payload)

        for split in 1..<bytes.count {
            let framer = StreamFramer()

            let first = Data(bytes.prefix(split))
            let second = Data(bytes.dropFirst(split))

            let firstMessages = try framer.feed(first)

            #expect(
                firstMessages.isEmpty,
                "Premature message at split \(split)"
            )

            let secondMessages = try framer.feed(second)

            #expect(secondMessages.count == 1)

            #expect(
                secondMessages[0].payload == payload
            )
        }

        print("[FramerTest] Every two-chunk boundary: PASS")
    }

    private static func testByteByByte() throws {
        let framer = StreamFramer()

        let payload = Data("Tiny tiny packets!".utf8)

        let bytes = makeDiagnostic(payload: payload)

        var received: [StreamMessage] = []

        for byte in bytes {
            let messages = try framer.feed(
                Data([byte])
            )

            received.append(contentsOf: messages)
        }

        #expect(received.count == 1)
        #expect(received[0].payload == payload)

        print("[FramerTest] Byte-by-byte fragmentation: PASS")
    }

    private static func testCoalescedMessages() throws {
        let framer = StreamFramer()

        let payloadA = Data("First".utf8)
        let payloadB = Data("Second".utf8)
        let payloadC = Data("Third".utf8)

        var bytes = makeDiagnostic(payload: payloadA)

        bytes.append(
            makeDiagnostic(payload: payloadB)
        )

        bytes.append(
            makeDiagnostic(payload: payloadC)
        )

        let messages = try framer.feed(bytes)

        #expect(messages.count == 3)

        #expect(messages[0].payload == payloadA)
        #expect(messages[1].payload == payloadB)
        #expect(messages[2].payload == payloadC)

        print("[FramerTest] Coalesced messages: PASS")
    }

    private static func expectRejected(
        _ bytes: Data,
        name: String
    ) throws {
        let framer = StreamFramer()

        do {
            _ = try framer.feed(bytes)
        } catch {
            print(
                "[FramerTest] \(name): PASS",
                "(\(error))"
            )

            return
        }

        throw TestError.unexpectedAcceptance(name)
    }

    private static func testMalformedHeaders() throws {
        // Invalid magic.

        var badMagic = makeDiagnostic()
        badMagic[0] = 0xFF

        try expectRejected(
            badMagic,
            name: "Invalid magic rejected"
        )

        // Unsupported protocol version.

        var badVersion = makeDiagnostic()
        badVersion[4] = 0xFF

        try expectRejected(
            badVersion,
            name: "Unsupported version rejected"
        )

        var oldVersion = makeDiagnostic()
        oldVersion[4] = 0x01
        try expectRejected(
            oldVersion, name: "NWP v1 header rejected after keyboard flags change")

        // Unknown message type.

        var badType = makeDiagnostic()
        badType[5] = 0xFF

        try expectRejected(
            badType,
            name: "Unknown message type rejected"
        )

        // Unknown flag bit: 0x8000.

        var badFlags = makeDiagnostic()
        badFlags[6] = 0x80

        try expectRejected(
            badFlags,
            name: "Unknown flag rejected"
        )

        // Known keyframe flag on a diagnostic message.

        var wrongFlags = makeDiagnostic()
        wrongFlags[7] = 0x01

        try expectRejected(
            wrongFlags,
            name: "Inappropriate keyframe flag rejected"
        )
    }

    private static func setPayloadLength(
        _ length: UInt32,
        in bytes: inout Data
    ) {
        bytes[20] = UInt8(
            truncatingIfNeeded: length >> 24
        )

        bytes[21] = UInt8(
            truncatingIfNeeded: length >> 16
        )

        bytes[22] = UInt8(
            truncatingIfNeeded: length >> 8
        )

        bytes[23] = UInt8(
            truncatingIfNeeded: length
        )
    }

    private static func testPayloadLimits() throws {
        var oversized = Data(
            makeDiagnostic().prefix(24)
        )

        setPayloadLength(
            UInt32(16 * 1024 * 1024 + 1),
            in: &oversized
        )

        try expectRejected(
            oversized,
            name: "Global payload limit enforced"
        )

        var enormous = Data(
            makeDiagnostic().prefix(24)
        )

        setPayloadLength(
            UInt32.max,
            in: &enormous
        )

        try expectRejected(
            enormous,
            name: "UInt32 maximum length rejected"
        )

        var oversizedControl = Data(
            makeDiagnostic().prefix(24)
        )

        oversizedControl[5] =
            MessageType.sessionRequest.rawValue

        setPayloadLength(
            4097,
            in: &oversizedControl
        )

        try expectRejected(
            oversizedControl,
            name: "Control payload limit enforced"
        )

        var emptyControl = Data(
            makeDiagnostic().prefix(24)
        )

        emptyControl[5] =
            MessageType.sessionGrant.rawValue

        setPayloadLength(
            0,
            in: &emptyControl
        )

        try expectRejected(
            emptyControl,
            name: "Empty control payload rejected"
        )
    }

    private static func testSessionPayloadLimits() throws {
        var header = Data(
            makeDiagnostic().prefix(24)
        )

        // Touch payload cannot exceed 31 bytes (5 contacts),
        // plus the 16-byte session UUID.

        header[5] = MessageType.touchInput.rawValue

        setPayloadLength(
            UInt32(SessionPayload.headerSize + TouchInput.maximumPayloadSize + 1),
            in: &header
        )

        try expectRejected(
            header,
            name: "Oversized touch payload rejected"
        )

        // A keyframe request carries only a session UUID.

        header[5] =
            MessageType.requestKeyframe.rawValue

        setPayloadLength(17, in: &header)

        try expectRejected(
            header,
            name: "Nonempty keyframe body rejected"
        )

        setPayloadLength(15, in: &header)

        try expectRejected(
            header,
            name: "Truncated session UUID rejected"
        )

        // Video frames require a nonempty body.

        header[5] = MessageType.videoFrame.rawValue

        setPayloadLength(16, in: &header)

        try expectRejected(
            header,
            name: "Empty video frame rejected"
        )

        // Video configuration also has a specific limit.

        header[5] =
            MessageType.videoConfiguration.rawValue

        setPayloadLength(
            UInt32(128 * 1024 + 17),
            in: &header
        )

        try expectRejected(
            header,
            name: "Oversized video configuration rejected"
        )
    }

    private static func testEndOfStream() throws {
        let bytes = makeDiagnostic()

        // Empty stream is valid.

        do {
            let framer = StreamFramer()

            try framer.finish()

            print("[FramerTest] Empty EOF accepted: PASS")
        }

        // Complete message followed by EOF.

        do {
            let framer = StreamFramer()

            let messages = try framer.feed(bytes)

            #expect(messages.count == 1)

            try framer.finish()

            print("[FramerTest] Clean EOF accepted: PASS")
        }

        // Every incomplete prefix must fail at EOF.

        for split in 1..<bytes.count {
            let framer = StreamFramer()

            let messages = try framer.feed(
                Data(bytes.prefix(split))
            )

            #expect(messages.isEmpty)

            do {
                try framer.finish()
            } catch {
                continue
            }

            throw TestError.unexpectedAcceptance(
                "Truncated EOF at offset \(split)"
            )
        }

        print("[FramerTest] Truncated EOF rejected: PASS")
    }

    private static func testBufferBoundary() throws {
        let maximumPayload = 16 * 1024 * 1024

        let maximumBuffered =
            24 + maximumPayload + 65536

        // A valid session-bound video frame.
        // Its body is synthetic, not actual H.264.

        let payload = Data(
            repeating: 0x00,
            count: maximumPayload
        )

        let message = StreamMessage(
            type: .videoFrame,
            flags: [],
            sequenceNumber: 1,
            timestamp: 0,
            payload: payload
        )

        let bytes = message.serialize()

        let framer = StreamFramer()

        // Leave exactly one byte missing.

        let incomplete = Data(
            bytes.dropLast()
        )

        let messages = try framer.feed(incomplete)

        #expect(messages.isEmpty)

        print("[FramerTest] Maximum incomplete frame buffered: PASS")

        // An append exceeding the combined buffer cap.

        let excess = Data(
            repeating: 0x00,
            count: maximumBuffered - incomplete.count + 1
        )

        do {
            _ = try framer.feed(excess)
        } catch StreamFramerError.bufferOverflow {
            print("[FramerTest] Combined buffer limit enforced: PASS")

            let completed = try framer.feed(
                Data(bytes.suffix(1))
            )

            #expect(completed.count == 1)
            #expect(completed[0].payload == payload)

            try framer.finish()

            print("[FramerTest] Rejected append preserved buffer: PASS")

            return
        }

        throw TestError.unexpectedAcceptance(
            "Combined buffer overflow"
        )
    }
}
