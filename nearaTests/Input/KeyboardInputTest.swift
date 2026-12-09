//
//  KeyboardInputTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct KeyboardInputTest {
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

            print("[KeyboardInput] PASS:", description)
        }

        typealias Input = KeyboardInput

        try check(
            Input.released.serialize() == Data([0, 0, 0]),
            "Release-all encoding"
        )

        try check(
            Input.deserialize(Data([0, 0, 0])) == .released,
            "Release-all decoding"
        )

        let input = Input(
            modifiers: 0x02,
            keys: [0x04]
        )

        try check(
            input.serialize() == Data([0, 0x02, 0x01, 0x04]),
            "Shift + A encoding"
        )

        try check(
            Input.deserialize(
                Data([0, 0x02, 0x01, 0x04])
            ) == input,
            "Shift + A decoding"
        )

        let unordered = Input(
            modifiers: 0,
            keys: [9, 4, 7]
        )

        try check(
            unordered.serialize() == Data([0, 0, 3, 4, 7, 9]),
            "Canonical key ordering"
        )

        try check(
            Input.deserialize(
                Data([0, 0, 2, 4, 4])
            ) == nil,
            "Duplicate usages rejected"
        )

        try check(
            Input.deserialize(
                Data([0, 0, 2, 5, 4])
            ) == nil,
            "Unsorted usages rejected"
        )

        try check(
            Input.deserialize(
                Data([0, 0, 1, 0])
            ) == nil,
            "Reserved usage rejected"
        )

        try check(
            Input.deserialize(
                Data([0, 0, 1, 1])
            ) == nil,
            "Wire rollover usage rejected"
        )

        try check(
            Input.deserialize(
                Data([0, 0, 1, 0xE0])
            ) == nil,
            "Modifier usage rejected in key list"
        )

        try check(
            Input.deserialize(
                Data([0, 0, 1, 0x66])
            ) == nil,
            "Unsupported usage rejected"
        )

        try check(
            Input.deserialize(Data()) == nil,
            "Empty payload rejected"
        )

        try check(
            Input.deserialize(Data([0])) == nil,
            "Truncated header rejected"
        )

        try check(
            Input.deserialize(
                Data([0, 0, 2, 4])
            ) == nil,
            "Truncated key list rejected"
        )

        try check(
            Input.deserialize(
                Data([0, 0, 1, 4, 5])
            ) == nil,
            "Trailing bytes rejected"
        )

        let maximum = Input(
            modifiers: 0xFF,
            keys: Set(UInt8(4)...UInt8(35))
        )

        try check(
            maximum.serialize()?.count == Input.maximumPayloadSize,
            "Maximum payload size"
        )

        try check(
            maximum.serialize()
                .flatMap { Input.deserialize($0) }
                == maximum,
            "Maximum snapshot round-trip"
        )

        let oversized = Input(
            modifiers: 0,
            keys: Set(UInt8(4)...UInt8(36))
        )

        try check(
            oversized.serialize() == nil,
            "Oversized snapshot rejected"
        )

        try check(
            Input.deserialize(
                Data(
                    [0, 0, 33] + Array(UInt8(4)...UInt8(36))
                )
            ) == nil,
            "Oversized wire count rejected"
        )

        try check(
            KeyboardReportBuilder.build(input) == Data([2, 0, 4, 0, 0, 0, 0, 0]),
            "Native report translation"
        )

        try check(
            KeyboardReportBuilder.build(
                .released
            ) == KeyboardReportBuilder.released,
            "Native release translation"
        )

        try check(
            KeyboardReportBuilder.build(maximum) == Data([255, 0, 1, 1, 1, 1, 1, 1]),
            "Large snapshot becomes HID rollover"
        )

        // Every possible modifier mask is valid.
        for raw in 0...255 {
            let snapshot = Input(
                modifiers: UInt8(raw),
                keys: [0x04, 0x65]
            )

            try check(
                snapshot.serialize()
                    .flatMap {
                        Input.deserialize($0)
                    } == snapshot,
                "Modifier mask \(raw) round-trip"
            )
        }

        let fnOnly = Input(modifiers: 0, keys: [], fnPressed: true)
        try check(!fnOnly.isReleased, "Fn-only is not released")
        try check(fnOnly.serialize() == Data([0x01, 0, 0]), "Fn-only encodes flag bit 0")

        let chord = Input(modifiers: 0x02, keys: [0x50], fnPressed: true)  // Fn+Shift+Left
        try check(
            chord.serialize().flatMap { Input.deserialize($0) } == chord,
            "Fn chord round-trips")

        for reserved: UInt8 in [0x02, 0x80, 0xFE, 0xFF] {
            try check(
                Input.deserialize(Data([reserved, 0, 0])) == nil,
                "Reserved flag \(reserved) rejected")
        }

        print("[KeyboardInput] ALL CHECKS PASSED")
    }
}
