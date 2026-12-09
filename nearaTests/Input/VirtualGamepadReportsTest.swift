//
//  VirtualGamepadReportsTest.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct VirtualGamepadReportsTest {
    /// Adds up the bits of every Input item, reading the HID descriptor the
    /// way a host does, so a descriptor edit cannot silently drift from `build`.
    private func inputBitCount(of descriptor: Data) -> Int {
        let bytes = Array(descriptor)
        var index = 0
        var reportSize = 0
        var reportCount = 0
        var bits = 0

        while index < bytes.count {
            let prefix = bytes[index]
            let size = prefix & 0x03 == 3 ? 4 : Int(prefix & 0x03)
            let type = (prefix >> 2) & 0x03
            let tag = prefix >> 4
            var value = 0

            for offset in 0..<size where index + 1 + offset < bytes.count {
                value |= Int(bytes[index + 1 + offset]) << (8 * offset)
            }

            switch (type, tag) {
            case (1, 7): reportSize = value
            case (1, 9): reportCount = value
            case (0, 8): bits += reportSize * reportCount
            default: break
            }

            index += 1 + size
        }

        return bits
    }

    @Test func descriptorMatchesTheReportSize() {
        let payloadBytes = VirtualGamepadReports.reportSize - 1

        #expect(inputBitCount(of: VirtualGamepadReports.descriptor) == payloadBytes * 8)
        #expect(VirtualGamepadReports.neutral.count == VirtualGamepadReports.reportSize)
    }

    @Test func neutralReportCentersTheSticksAndReleasesEverything() {
        let report = Array(VirtualGamepadReports.neutral)

        #expect(report[0] == VirtualGamepadReports.reportID)
        #expect(Array(report[1...8]) == [0x00, 0x80, 0x00, 0x80, 0x00, 0x80, 0x00, 0x80])
        #expect(Array(report[9...12]) == [0, 0, 0, 0])
        #expect(report[13] == VirtualGamepadReports.hatReleased)
        #expect(Array(report[14...15]) == [0, 0])
    }

    @Test func sticksCoverTheFullRangeAndInvertY() {
        #expect(VirtualGamepadReports.stickValue(0, inverted: false) == 0x8000)
        #expect(VirtualGamepadReports.stickValue(32767, inverted: false) == 0xFFFF)
        #expect(VirtualGamepadReports.stickValue(-32767, inverted: false) == 1)

        // Pushed up on the wire is a small Y value in HID.
        #expect(VirtualGamepadReports.stickValue(32767, inverted: true) == 1)
        #expect(VirtualGamepadReports.stickValue(-32767, inverted: true) == 0xFFFF)
    }

    @Test func triggersScaleToTenBits() {
        #expect(VirtualGamepadReports.triggerValue(0) == 0)
        #expect(VirtualGamepadReports.triggerValue(255) == 1023)
        #expect(VirtualGamepadReports.triggerValue(128) == 514)
    }

    @Test func dpadBecomesAHatSwitch() {
        let expected: [(GamepadButtons, UInt8)] = [
            ([.dpadUp], 1), ([.dpadUp, .dpadRight], 2), ([.dpadRight], 3),
            ([.dpadDown, .dpadRight], 4), ([.dpadDown], 5), ([.dpadDown, .dpadLeft], 6),
            ([.dpadLeft], 7), ([.dpadUp, .dpadLeft], 8), ([], 0), ([.a], 0),
        ]

        for (buttons, hat) in expected { #expect(VirtualGamepadReports.hat(for: buttons) == hat) }
    }

    @Test func faceAndShoulderButtonsUseTheXboxUsages() {
        func buttonBits(_ buttons: GamepadButtons) -> UInt16 {
            let report = VirtualGamepadReports.build(GamepadInput(slot: 0, buttons: buttons))
            return UInt16(report[14]) | UInt16(report[15]) << 8
        }

        #expect(buttonBits([.a]) == 1 << 0)
        #expect(buttonBits([.b]) == 1 << 1)
        #expect(buttonBits([.x]) == 1 << 3)
        #expect(buttonBits([.y]) == 1 << 4)
        #expect(buttonBits([.leftShoulder]) == 1 << 6)
        #expect(buttonBits([.rightShoulder]) == 1 << 7)
        #expect(buttonBits([.view]) == 1 << 10)
        #expect(buttonBits([.menu]) == 1 << 11)
        #expect(buttonBits([.guide]) == 1 << 12)
        #expect(buttonBits([.leftStick]) == 1 << 13)
        #expect(buttonBits([.rightStick]) == 1 << 14)
        #expect(buttonBits([.dpadUp, .dpadLeft]) == 0)
    }

    @Test func aFullStateLandsInTheRightBytes() {
        let report = Array(
            VirtualGamepadReports.build(
                GamepadInput(
                    slot: 0, buttons: [.a, .dpadDown], leftTrigger: 255, rightTrigger: 0,
                    leftStickX: 32767, leftStickY: 32767, rightStickX: -32767, rightStickY: 0)))

        #expect(report.count == VirtualGamepadReports.reportSize)
        #expect(Array(report[1...2]) == [0xFF, 0xFF])  // left X, full right
        #expect(Array(report[3...4]) == [0x01, 0x00])  // left Y, full up
        #expect(Array(report[5...6]) == [0x01, 0x00])  // right X, full left
        #expect(Array(report[7...8]) == [0x00, 0x80])  // right Y, centered
        #expect(Array(report[9...10]) == [0xFF, 0x03])  // left trigger
        #expect(Array(report[11...12]) == [0x00, 0x00])  // right trigger
        #expect(report[13] == 5)  // hat south
        #expect(Array(report[14...15]) == [0x01, 0x00])  // A
    }
}
