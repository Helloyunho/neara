//
//  SessionKeyboardReports.swift
//  neara
//
//  Created by Helloyunho on 12/4/26.
//
//  Production session keyboard: a boot-style keyboard
//  (report ID 1) plus a one-slot consumer control
//  (report ID 2) for media keys.
//
import Foundation

enum KeyboardReportBuilder {
    static let maximumKeys = 6
    static let reportSize = 8
    static let released = Data(repeating: 0, count: reportSize)

    static func build(modifiers: UInt8, keys: Set<UInt8>) -> Data? {
        guard keys.allSatisfy({ (0x04...0x65).contains($0) }) else { return nil }
        var bytes: [UInt8] = [modifiers, 0x00]
        if keys.count > maximumKeys {
            bytes += Array(repeating: 0x01, count: maximumKeys)
        } else {
            bytes += keys.sorted()

            bytes += Array(repeating: 0, count: maximumKeys - keys.count)
        }

        return Data(bytes)
    }

    static func build(_ input: KeyboardInput) -> Data? {
        guard input.isValid else { return nil }

        return build(modifiers: input.modifiers, keys: input.keys)
    }
}

enum SessionKeyboardReports {
    // MARK: - Types

    struct Reports: Equatable {
        let keyboard: Data
        /// Active media usage, or nil when none is held.
        /// With several held, the lowest usage wins
        /// (the consumer report has one slot).
        let consumerUsage: UInt16?
    }

    // MARK: - Properties

    static let keyboardReportID: UInt8 = 0x01
    static let consumerReportID: UInt8 = 0x02

    static let descriptor = Data([
        0x05, 0x01,  // Generic Desktop
        0x09, 0x06,  // Keyboard
        0xA1, 0x01,  // Application Collection
        0x85, 0x01,  //   Report ID 1

        0x05, 0x07,  //   Keyboard Usage Page
        0x19, 0xE0,  //   Left Control
        0x29, 0xE7,  //   Right GUI
        0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02,  //   Input: modifiers

        0x75, 0x08, 0x95, 0x01, 0x81, 0x03,  //   Input: reserved

        0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x15, 0x00, 0x25, 0x65, 0x75, 0x08, 0x95, 0x06, 0x81,
        0x00,  //   Input: six keys
        0xC0,

        0x05, 0x0C,  // Consumer
        0x09, 0x01,  // Consumer Control
        0xA1, 0x01,  // Application Collection
        0x85, 0x02,  //   Report ID 2
        0x15, 0x00, 0x26, 0xFF, 0x03,  //   Logical Maximum 0x3FF
        0x19, 0x00, 0x2A, 0xFF, 0x03,  //   Usage Maximum 0x3FF
        0x75, 0x10,  //   Report Size 16
        0x95, 0x01,  //   Report Count 1
        0x81, 0x00,  //   Input: Data, Array
        0xC0,
    ])

    static let releasedKeyboard = Data([keyboardReportID]) + KeyboardReportBuilder.released
    static let releasedConsumer = consumer(nil)
    static let released = [releasedKeyboard, releasedConsumer]

    // MARK: - Methods

    static func build(_ input: KeyboardInput) -> Reports? {
        guard input.isValid else { return nil }

        let output = FnKeyTranslator.translate(keys: input.keys, fnPressed: input.fnPressed)

        guard
            let keyboard = KeyboardReportBuilder.build(
                modifiers: input.modifiers, keys: output.keys)
        else { return nil }

        return Reports(
            keyboard: Data([keyboardReportID]) + keyboard,
            consumerUsage: output.consumerUsages.min())
    }

    static func consumer(_ usage: UInt16?) -> Data {
        let value = usage ?? 0
        return Data([consumerReportID, UInt8(value & 0xFF), UInt8(value >> 8)])
    }
}
