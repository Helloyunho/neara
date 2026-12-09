//
//  VirtualGamepadReports.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation

/// The HID identity and report layout of the virtual gamepad.
///
/// The layout is that of the Xbox One S controller over Bluetooth (model
/// 1708): two 16-bit sticks, two 10-bit triggers, a hat switch and 15
/// buttons in one 16-byte input report. macOS and the games on it recognize
/// that controller by vendor and product ID and read exactly this layout, so
/// a virtual device that reuses both shows up as an ordinary Xbox pad.
///
/// Neither the layout nor the pad's recognition by GameController.framework
/// could be checked against a real game in the session that wrote this.
nonisolated enum VirtualGamepadReports {
    // MARK: - Properties

    static let vendorID: UInt32 = 0x045E
    static let productID: UInt32 = 0x02FD

    static let reportID: UInt8 = 0x01
    static let reportSize = 16

    static let rumbleReportID: UInt8 = 0x03
    /// Report ID, enable flags, four magnitudes, duration, start delay, loop count.
    static let rumbleReportSize = 9

    /// Hat switch values: 1 is north, then clockwise; 0 is released.
    static let hatReleased: UInt8 = 0

    static let descriptor = Data([
        0x05, 0x01,  // Usage Page (Generic Desktop)
        0x09, 0x05,  // Usage (Game Pad)
        0xA1, 0x01,  // Collection (Application)
        0x85, reportID,  //   Report ID

        // Left stick X, Y: 16 bits, centered at 0x8000
        0x09, 0x01, 0xA1, 0x00,  //   Usage (Pointer), Collection (Physical)
        0x09, 0x30, 0x09, 0x31,  //     Usage (X), Usage (Y)
        0x15, 0x00, 0x27, 0xFF, 0xFF, 0x00, 0x00,  //     Logical 0...65535
        0x95, 0x02, 0x75, 0x10, 0x81, 0x02,  //     Input (2 x 16 bits)
        0xC0,

        // Right stick X, Y
        0x09, 0x01, 0xA1, 0x00, 0x09, 0x32, 0x09, 0x35,  //     Usage (Z), Usage (Rz)
        0x15, 0x00, 0x27, 0xFF, 0xFF, 0x00, 0x00, 0x95, 0x02, 0x75, 0x10, 0x81, 0x02, 0xC0,

        // Left trigger: 10 bits + 6 bits padding
        0x05, 0x02, 0x09, 0xC5,  //   Usage Page (Simulation), Usage (Brake)
        0x15, 0x00, 0x26, 0xFF, 0x03, 0x95, 0x01, 0x75, 0x0A, 0x81, 0x02,
        0x15, 0x00, 0x25, 0x00, 0x75, 0x06, 0x95, 0x01, 0x81, 0x03,

        // Right trigger: 10 bits + 6 bits padding
        0x05, 0x02, 0x09, 0xC4,  //   Usage (Accelerator)
        0x15, 0x00, 0x26, 0xFF, 0x03, 0x95, 0x01, 0x75, 0x0A, 0x81, 0x02,
        0x15, 0x00, 0x25, 0x00, 0x75, 0x06, 0x95, 0x01, 0x81, 0x03,

        // Hat switch: 4 bits (1...8, outside that range = released) + 4 bits padding
        0x05, 0x01, 0x09, 0x39, 0x15, 0x01, 0x25, 0x08, 0x35, 0x00, 0x46, 0x3B, 0x01, 0x66, 0x14,
        0x00, 0x75, 0x04, 0x95, 0x01, 0x81, 0x42,
        0x75, 0x04, 0x95, 0x01, 0x15, 0x00, 0x25, 0x00, 0x35, 0x00, 0x45, 0x00, 0x65, 0x00, 0x81,
        0x03,

        // Buttons 1...15 + 1 bit padding
        0x05, 0x09, 0x19, 0x01, 0x29, 0x0F, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x0F, 0x81,
        0x02,
        0x15, 0x00, 0x25, 0x00, 0x75, 0x01, 0x95, 0x01, 0x81, 0x03,

        // Output report 3: force feedback (Physical Interface Device page)
        0x05, 0x0F, 0x09, 0x21, 0x85, rumbleReportID, 0xA1, 0x02,
        0x09, 0x97, 0x15, 0x00, 0x25, 0x01, 0x75, 0x04, 0x95, 0x01, 0x91, 0x02,  //   Enable Actuators
        0x15, 0x00, 0x25, 0x00, 0x75, 0x04, 0x95, 0x01, 0x91, 0x03,  //   padding
        0x09, 0x70, 0x15, 0x00, 0x25, 0x64, 0x75, 0x08, 0x95, 0x04, 0x91, 0x02,  //   4 magnitudes, 0...100
        0x09, 0x50, 0x66, 0x01, 0x10, 0x55, 0x0E, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95,
        0x01, 0x91, 0x02,  //   Duration, 10 ms units
        0x09, 0xA7, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x01, 0x91, 0x02,  //   Start delay
        0x65, 0x00, 0x55, 0x00, 0x09, 0x7C, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x01,
        0x91, 0x02,  //   Loop count
        0xC0,

        0xC0,  // End Collection
    ])

    /// Button usage (1-based) of each wire button in the Xbox One S layout.
    /// Usages 3, 6, 9 and 10 are unused there.
    private static let usages: [(GamepadButtons, Int)] = [
        (.a, 1), (.b, 2), (.x, 4), (.y, 5), (.leftShoulder, 7), (.rightShoulder, 8), (.view, 11),
        (.menu, 12), (.guide, 13), (.leftStick, 14), (.rightStick, 15),
    ]

    static let neutral = build(.neutral(slot: 0))

    // MARK: - Methods

    static func hat(for buttons: GamepadButtons) -> UInt8 {
        let up = buttons.contains(.dpadUp)
        let down = buttons.contains(.dpadDown)
        let left = buttons.contains(.dpadLeft)
        let right = buttons.contains(.dpadRight)

        switch (up, down, left, right) {
        case (true, false, false, false): return 1
        case (true, false, false, true): return 2
        case (false, false, false, true): return 3
        case (false, true, false, true): return 4
        case (false, true, false, false): return 5
        case (false, true, true, false): return 6
        case (false, false, true, false): return 7
        case (true, false, true, false): return 8
        default: return hatReleased
        }
    }

    /// A stick axis as an unsigned 16-bit HID value. HID Y grows downward,
    /// the wire format's grows upward, so Y axes pass `inverted: true`.
    static func stickValue(_ axis: Int16, inverted: Bool) -> UInt16 {
        let signed = inverted ? -Int32(axis) : Int32(axis)
        return UInt16(clamping: signed + 32768)
    }

    static func triggerValue(_ trigger: UInt8) -> UInt16 {
        UInt16((Int(trigger) * 1023 + 127) / 255)
    }

    /// Reads a force-feedback output report the Mac's game sent to the pad.
    ///
    /// Magnitudes are 0...100 in the order left trigger, right trigger, heavy
    /// motor, light motor. `duration` is how long the effect should last
    /// (nil: until the next report). `data` may or may not start with the
    /// report ID, depending on how CoreHID delivers it.
    static func rumble(fromOutputReport data: Data, slot: UInt8) -> (
        rumble: GamepadRumble, duration: Duration?
    )? {
        var bytes = Array(data)

        if bytes.count == rumbleReportSize, bytes[0] == rumbleReportID { bytes.removeFirst() }

        guard bytes.count == rumbleReportSize - 1 else { return nil }

        // The per-actuator enable bits are not used: games zero the motors
        // they do not want, and the bit order could not be verified.
        let enabled = bytes[0] & 0x0F != 0

        func level(_ magnitude: UInt8) -> UInt8 {
            enabled ? UInt8((min(Int(magnitude), 100) * 255 + 50) / 100) : 0
        }

        let rumble = GamepadRumble(
            slot: slot, leftMotor: level(bytes[3]), rightMotor: level(bytes[4]),
            leftTrigger: level(bytes[1]), rightTrigger: level(bytes[2]))

        let duration = bytes[5] == 0 ? nil : Duration.milliseconds(Int(bytes[5]) * 10)

        return (rumble, duration)
    }

    static func build(_ input: GamepadInput) -> Data {
        var report = Data()
        report.reserveCapacity(reportSize)
        report.append(reportID)

        for value in [
            stickValue(input.leftStickX, inverted: false),
            stickValue(input.leftStickY, inverted: true),
            stickValue(input.rightStickX, inverted: false),
            stickValue(input.rightStickY, inverted: true),
            triggerValue(input.leftTrigger), triggerValue(input.rightTrigger),
        ] {
            report.append(UInt8(value & 0xFF))
            report.append(UInt8(value >> 8))
        }

        report.append(hat(for: input.buttons))

        var buttonBits: UInt16 = 0
        for (button, usage) in usages where input.buttons.contains(button) {
            buttonBits |= 1 << UInt16(usage - 1)
        }

        report.append(UInt8(buttonBits & 0xFF))
        report.append(UInt8(buttonBits >> 8))

        return report
    }
}
