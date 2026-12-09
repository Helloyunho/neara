//
//  GamepadInputTest.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct GamepadInputTest {
    private let sample = GamepadInput(
        slot: 1, buttons: [.a, .rightShoulder, .dpadUp, .dpadLeft], leftTrigger: 200,
        rightTrigger: 7, leftStickX: -32767, leftStickY: 1234, rightStickX: 32767,
        rightStickY: -1)

    @Test func roundTripsEveryField() throws {
        let data = try #require(sample.serialize())

        #expect(data.count == GamepadInput.payloadSize)
        #expect(GamepadInput.deserialize(data) == sample)
    }

    @Test func wireLayoutIsStable() throws {
        let data = try #require(
            GamepadInput(
                slot: 1, buttons: [.a, .dpadRight], leftTrigger: 0x10, rightTrigger: 0x20,
                leftStickX: 0x0102, leftStickY: -2, rightStickX: 0, rightStickY: 0x7FFF
            ).serialize())

        #expect(
            Array(data) == [
                0x01, 0x01, 0x40, 0x01, 0x10, 0x20, 0x01, 0x02, 0xFF, 0xFE, 0x00, 0x00, 0x7F, 0xFF,
            ])
    }

    @Test func disconnectedSnapshotRoundTrips() throws {
        let data = try #require(GamepadInput.disconnected(slot: 0).serialize())

        let decoded = try #require(GamepadInput.deserialize(data))
        #expect(!decoded.isConnected)
        #expect(decoded.isNeutral)
    }

    @Test func rejectsWrongPayloadSize() throws {
        let data = try #require(sample.serialize())

        #expect(GamepadInput.deserialize(data.dropLast()) == nil)
        #expect(GamepadInput.deserialize(data + [0]) == nil)
        #expect(GamepadInput.deserialize(Data()) == nil)
    }

    @Test func rejectsSlotsBeyondTheMaximum() throws {
        var data = try #require(sample.serialize())
        data[0] = UInt8(GamepadInput.maximumSlots)

        #expect(GamepadInput.deserialize(data) == nil)
        #expect(GamepadInput(slot: UInt8(GamepadInput.maximumSlots)).serialize() == nil)
    }

    @Test func rejectsUnknownFlagsAndButtons() throws {
        var flags = try #require(sample.serialize())
        flags[1] = 0x03
        #expect(GamepadInput.deserialize(flags) == nil)

        var buttons = try #require(sample.serialize())
        buttons[2] = 0x80
        #expect(GamepadInput.deserialize(buttons) == nil)
    }

    @Test func rejectsOppositeDpadDirections() throws {
        let upDown = GamepadInput(slot: 0, buttons: [.dpadUp, .dpadDown])
        let leftRight = GamepadInput(slot: 0, buttons: [.dpadLeft, .dpadRight])

        #expect(upDown.serialize() == nil)
        #expect(leftRight.serialize() == nil)

        #expect(GamepadInput.sanitizedDpad([.dpadUp, .dpadDown, .a]) == [.a])
        #expect(GamepadInput.sanitizedDpad([.dpadUp, .dpadLeft]) == [.dpadUp, .dpadLeft])
    }

    @Test func rejectsTheAsymmetricAxisValue() throws {
        var data = try #require(sample.serialize())
        data[6] = 0x80
        data[7] = 0x00

        #expect(GamepadInput.deserialize(data) == nil)
    }

    @Test func disconnectedControllerMustBeNeutral() throws {
        var data = try #require(GamepadInput.disconnected(slot: 0).serialize())
        data[2] = 0x00
        data[3] = 0x01

        #expect(GamepadInput.deserialize(data) == nil)
        #expect(GamepadInput(slot: 0, isConnected: false, buttons: .a).serialize() == nil)
    }

    @Test func quantizesAxesAndTriggers() {
        #expect(GamepadInput.quantizeAxis(0) == 0)
        #expect(GamepadInput.quantizeAxis(1) == 32767)
        #expect(GamepadInput.quantizeAxis(-1) == -32767)
        #expect(GamepadInput.quantizeAxis(5) == 32767)
        #expect(GamepadInput.quantizeAxis(-5) == -32767)
        #expect(GamepadInput.quantizeAxis(.nan) == 0)
        #expect(GamepadInput.quantizeAxis(.infinity) == 0)

        #expect(GamepadInput.quantizeTrigger(0) == 0)
        #expect(GamepadInput.quantizeTrigger(1) == 255)
        #expect(GamepadInput.quantizeTrigger(0.5) == 128)
        #expect(GamepadInput.quantizeTrigger(-1) == 0)
        #expect(GamepadInput.quantizeTrigger(.nan) == 0)
    }
}

@Suite struct GamepadStateFilterTest {
    /// Wraps the mutating filter so `#expect` can call it.
    private final class Filter {
        private var filter = GamepadStateFilter()

        func accept(sequence: UInt32, slot: UInt8) -> Bool {
            filter.accept(sequence: sequence, slot: slot)
        }
    }

    @Test func acceptsIncreasingSequences() {
        let filter = Filter()

        #expect(filter.accept(sequence: 0, slot: 0))
        #expect(filter.accept(sequence: 1, slot: 0))
        #expect(filter.accept(sequence: 5, slot: 0))
    }

    @Test func dropsDuplicatesAndStaleSnapshots() {
        let filter = Filter()

        #expect(filter.accept(sequence: 10, slot: 0))
        #expect(!filter.accept(sequence: 10, slot: 0))
        #expect(!filter.accept(sequence: 9, slot: 0))
        #expect(filter.accept(sequence: 11, slot: 0))
    }

    @Test func keepsSlotsIndependent() {
        let filter = Filter()

        #expect(filter.accept(sequence: 10, slot: 0))
        #expect(filter.accept(sequence: 4, slot: 1))
        #expect(!filter.accept(sequence: 4, slot: 1))
    }

    @Test func survivesSequenceWraparound() {
        let filter = Filter()

        #expect(filter.accept(sequence: UInt32.max - 1, slot: 0))
        #expect(filter.accept(sequence: UInt32.max, slot: 0))
        #expect(filter.accept(sequence: 0, slot: 0))
        #expect(!filter.accept(sequence: UInt32.max, slot: 0))
    }

    @Test func rejectsUnknownSlots() {
        let filter = Filter()

        #expect(!filter.accept(sequence: 1, slot: UInt8(GamepadInput.maximumSlots)))
    }
}

@Suite struct GamepadRumbleTest {
    @Test func roundTrips() throws {
        let rumble = GamepadRumble(
            slot: 1, leftMotor: 255, rightMotor: 3, leftTrigger: 0, rightTrigger: 90)

        let data = try #require(rumble.serialize())

        #expect(Array(data) == [1, 255, 3, 0, 90])
        #expect(GamepadRumble.deserialize(data) == rumble)
    }

    @Test func rejectsWrongSizeAndUnknownSlot() {
        #expect(GamepadRumble.deserialize(Data([0, 1, 2, 3])) == nil)
        #expect(GamepadRumble.deserialize(Data([0, 1, 2, 3, 4, 5])) == nil)
        #expect(GamepadRumble.deserialize(Data([UInt8(GamepadInput.maximumSlots), 0, 0, 0, 0])) == nil)
        #expect(GamepadRumble(slot: UInt8(GamepadInput.maximumSlots)).serialize() == nil)
    }

    @Test func parsesTheXboxOutputReport() throws {
        // enable, left trigger, right trigger, heavy, light, duration (10 ms), delay, loops
        let body: [UInt8] = [0x0F, 0, 100, 50, 10, 20, 0, 0]

        for bytes in [body, [VirtualGamepadReports.rumbleReportID] + body] {
            let parsed = try #require(
                VirtualGamepadReports.rumble(fromOutputReport: Data(bytes), slot: 1))

            #expect(
                parsed.rumble
                    == GamepadRumble(
                        slot: 1, leftMotor: 128, rightMotor: 26, leftTrigger: 0,
                        rightTrigger: 255))
            #expect(parsed.duration == .milliseconds(200))
        }
    }

    @Test func zeroDurationMeansUntilTheNextReport() throws {
        let parsed = try #require(
            VirtualGamepadReports.rumble(
                fromOutputReport: Data([0x0F, 0, 0, 100, 0, 0, 0, 0]), slot: 0))

        #expect(parsed.duration == nil)
    }

    @Test func disabledActuatorsStopTheRumble() throws {
        let parsed = try #require(
            VirtualGamepadReports.rumble(
                fromOutputReport: Data([0x00, 100, 100, 100, 100, 5, 0, 0]), slot: 0))

        #expect(parsed.rumble.isStopped)
    }

    @Test func rejectsMalformedReports() {
        #expect(VirtualGamepadReports.rumble(fromOutputReport: Data(), slot: 0) == nil)
        #expect(VirtualGamepadReports.rumble(fromOutputReport: Data(count: 5), slot: 0) == nil)
        #expect(VirtualGamepadReports.rumble(fromOutputReport: Data(count: 12), slot: 0) == nil)
    }

    @Test func clampsOversizedMagnitudes() throws {
        let parsed = try #require(
            VirtualGamepadReports.rumble(
                fromOutputReport: Data([0x0F, 0, 0, 255, 0, 0, 0, 0]), slot: 0))

        #expect(parsed.rumble.leftMotor == 255)
    }
}
