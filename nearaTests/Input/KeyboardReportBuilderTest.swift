//
//  KeyboardReportBuilderTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct KeyboardReportBuilderTest {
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

            print("[Keyboard] PASS:", description)
        }

        typealias Builder = KeyboardReportBuilder

        try check(
            Builder.released == Data(repeating: 0, count: 8),
            "Release-all report"
        )

        try check(
            Builder.build(
                modifiers: 0,
                keys: []
            ) == Builder.released,
            "Empty snapshot"
        )

        try check(
            Builder.build(
                modifiers: 0,
                keys: [0x04]
            )
                == Data([
                    0, 0, 4, 0, 0, 0, 0, 0,
                ]),
            "Single key"
        )

        try check(
            Builder.build(
                modifiers: 0x02,
                keys: [0x04]
            )
                == Data([
                    2, 0, 4, 0, 0, 0, 0, 0,
                ]),
            "Shift + A"
        )

        try check(
            Builder.build(
                modifiers: 0x08,
                keys: [0x06]
            )
                == Data([
                    8, 0, 6, 0, 0, 0, 0, 0,
                ]),
            "Command + C"
        )

        try check(
            Builder.build(
                modifiers: 0xFF,
                keys: []
            )
                == Data([
                    255, 0, 0, 0, 0, 0, 0, 0,
                ]),
            "All eight modifiers"
        )

        try check(
            Builder.build(
                modifiers: 0,
                keys: [0x09, 0x04, 0x07]
            )
                == Data([
                    0, 0, 4, 7, 9, 0, 0, 0,
                ]),
            "Deterministic key ordering"
        )

        try check(
            Builder.build(
                modifiers: 0,
                keys: Set(4...9)
            )
                == Data([
                    0, 0, 4, 5, 6, 7, 8, 9,
                ]),
            "Six-key capacity"
        )

        try check(
            Builder.build(
                modifiers: 0x02,
                keys: Set(4...10)
            )
                == Data([
                    2, 0, 1, 1, 1, 1, 1, 1,
                ]),
            "ErrorRollOver preserves modifiers"
        )

        try check(
            Builder.build(
                modifiers: 0,
                keys: [0xE1]
            ) == nil,
            "Modifiers rejected in ordinary slots"
        )

        try check(
            Builder.build(
                modifiers: 0,
                keys: [0x00]
            ) == nil,
            "Reserved usage rejected"
        )

        try check(
            Builder.build(
                modifiers: 0,
                keys: [0x01]
            ) == nil,
            "Caller-supplied rollover rejected"
        )

        try check(
            Builder.build(
                modifiers: 0,
                keys: [0x66]
            ) == nil,
            "Out-of-range usage rejected"
        )

        try check(
            Builder.build(
                modifiers: 0,
                keys: [0x65]
            )?.count == Builder.reportSize,
            "Maximum supported usage"
        )

        // Session reports with Fn handling.
        typealias Session = SessionKeyboardReports

        func session(
            _ keys: Set<UInt8>,
            fn: Bool,
            modifiers: UInt8 = 0
        ) -> Session.Reports? {
            Session.build(
                KeyboardInput(
                    modifiers: modifiers, keys: keys, fnPressed: fn
                ))
        }

        func keys(_ reports: Session.Reports?) -> Set<UInt8> {
            guard let data = reports?.keyboard else { return [] }
            return Set(data.dropFirst(3).filter { $0 != 0 })
        }

        try check(
            session([0x04], fn: false)?.keyboard.first == 0x01
                && session([0x04], fn: false)?.keyboard.count == 9,
            "Session keyboard report carries report ID 1"
        )

        let pairs: [(UInt8, UInt8, String)] = [
            (0x50, 0x4A, "Fn+Left -> Home"),
            (0x4F, 0x4D, "Fn+Right -> End"),
            (0x52, 0x4B, "Fn+Up -> Page Up"),
            (0x51, 0x4E, "Fn+Down -> Page Down"),
            (0x2A, 0x4C, "Fn+Backspace -> Forward Delete"),
        ]

        for (from, to, name) in pairs {
            try check(keys(session([from], fn: true)) == [to], name)
            try check(
                keys(session([from], fn: false)) == [from],
                "\(name) not applied without Fn"
            )
        }

        try check(
            keys(session([0x04, 0x50], fn: true)) == [0x04, 0x4A],
            "Fn leaves unmapped keys unchanged"
        )

        let shiftFnRight = session([0x4F], fn: true, modifiers: 0x02)
        try check(
            shiftFnRight?.keyboard.dropFirst().first == 0x02 && keys(shiftFnRight) == [0x4D],
            "Shift+Fn+Right -> Shift+End"
        )

        try check(
            session([], fn: true)
                == Session.Reports(
                    keyboard: Session.releasedKeyboard,
                    consumerUsage: nil
                ),
            "Standalone Fn sends empty reports"
        )

        let media: [(UInt8, UInt16, String)] = [
            (0x3A, 0x70, "F1 -> brightness down"),
            (0x3B, 0x6F, "F2 -> brightness up"),
            (0x40, 0xB6, "F7 -> previous track"),
            (0x41, 0xCD, "F8 -> play/pause"),
            (0x42, 0xB5, "F9 -> next track"),
            (0x43, 0xE2, "F10 -> mute"),
            (0x44, 0xEA, "F11 -> volume down"),
            (0x45, 0xE9, "F12 -> volume up"),
        ]

        for (fkey, usage, name) in media {
            let plain = session([fkey], fn: false)
            try check(
                plain?.consumerUsage == usage && keys(plain).isEmpty,
                name
            )

            let withFn = session([fkey], fn: true)
            try check(
                withFn?.consumerUsage == nil && keys(withFn) == [fkey],
                "Fn+\(name.prefix(while: { $0 != " " })) stays F-key"
            )
        }

        try check(
            session([0x3C], fn: false)?.consumerUsage == nil
                && keys(session([0x3C], fn: false)) == [0x3C],
            "F3 has no media mapping and stays F3"
        )

        try check(
            session([0x44, 0x45], fn: false)?.consumerUsage == 0xE9,
            "Two media keys: lowest usage wins the single slot"
        )

        try check(
            Session.consumer(0xE9) == Data([0x02, 0xE9, 0x00])
                && Session.releasedConsumer == Data([0x02, 0, 0]),
            "Consumer report layout"
        )

        print("[Keyboard] ALL CHECKS PASSED")
    }
}
