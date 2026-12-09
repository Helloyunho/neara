//
//  StylusInputTest.swift
//  nearaTests
//

import CoreGraphics
import Foundation
import Testing

@testable import neara_Server

@Suite struct StylusInputTest {
    @Test func roundTripSerialization() throws {
        let samples: [StylusInput] = [
            StylusInput(
                flags: [.inRange],
                x: 16384,
                y: 8192,
                pressure: 0,
                tiltX: -30,
                tiltY: 45,
                twist: 180
            ),
            StylusInput(
                flags: [.tip, .inRange],
                x: 32767,
                y: 32767,
                pressure: 4095,
                tiltX: 90,
                tiltY: -90,
                twist: 359
            ),
            StylusInput(
                flags: [.tip, .inRange, .barrelSwitch, .eraser],
                x: 100,
                y: 200,
                pressure: 1024,
                tiltX: 0,
                tiltY: 12,
                twist: 0
            ),
            .released,
        ]

        for sample in samples {
            let encoded = try #require(sample.serialize())
            #expect(encoded.count == StylusInput.payloadSize)
            #expect(StylusInput.deserialize(encoded) == sample)
        }
    }

    @Test func invalidInputsRejected() {
        let invalidInputs: [StylusInput] = [
            StylusInput(
                flags: StylusFlags(rawValue: 0x80),
                x: 0,
                y: 0,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            StylusInput(
                flags: [.tip],  // tip without inRange
                x: 0,
                y: 0,
                pressure: 100,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            StylusInput(
                flags: [.inRange],  // nonzero pressure without tip
                x: 0,
                y: 0,
                pressure: 1,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            StylusInput(
                flags: [.tip, .inRange],
                x: TouchInput.maxCoordinate + 1,
                y: 0,
                pressure: 100,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            StylusInput(
                flags: [.tip, .inRange],
                x: 0,
                y: TouchInput.maxCoordinate + 1,
                pressure: 100,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            StylusInput(
                flags: [.tip, .inRange],
                x: 0,
                y: 0,
                pressure: StylusInput.maxPressure + 1,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            StylusInput(
                flags: [.inRange],
                x: 0,
                y: 0,
                pressure: 0,
                tiltX: 91,
                tiltY: 0,
                twist: 0
            ),
            StylusInput(
                flags: [.inRange],
                x: 0,
                y: 0,
                pressure: 0,
                tiltX: 0,
                tiltY: -91,
                twist: 0
            ),
            StylusInput(
                flags: [.inRange],
                x: 0,
                y: 0,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 360
            ),
        ]

        for invalid in invalidInputs {
            #expect(!invalid.isValid)
            #expect(invalid.serialize() == nil)
        }

        #expect(StylusInput.deserialize(Data(repeating: 0, count: 10)) == nil)
        #expect(StylusInput.deserialize(Data(repeating: 0, count: 12)) == nil)
    }

    @Test func geometryNormalization() {
        #expect(StylusInput.normalizePressure(force: 0, maximumPossibleForce: 4) == 0)
        #expect(
            StylusInput.normalizePressure(force: 2, maximumPossibleForce: 4, gamma: 1.0) == 2048)
        let lightLinear = StylusInput.normalizePressure(
            force: 0.05,
            maximumPossibleForce: 4.167,
            gamma: 1.0
        )
        let lightCurved = StylusInput.normalizePressure(
            force: 0.05,
            maximumPossibleForce: 4.167
        )
        #expect(lightLinear < 60)
        #expect(lightCurved > 200)
        #expect(StylusInput.normalizePressure(force: 8, maximumPossibleForce: 4) == 4095)
        #expect(StylusInput.normalizePressure(force: 1, maximumPossibleForce: 0) == 0)
        #expect(StylusInput.normalizePressure(force: .nan, maximumPossibleForce: 4) == 0)

        let vertical = StylusInput.tiltDegrees(
            altitude: .pi / 2,
            azimuthUnitVector: CGVector(dx: 1, dy: 0)
        )
        #expect(vertical == (0, 0))

        let right45 = StylusInput.tiltDegrees(
            altitude: .pi / 4,
            azimuthUnitVector: CGVector(dx: 1, dy: 0)
        )
        #expect(right45 == (45, 0))

        let down45 = StylusInput.tiltDegrees(
            altitude: .pi / 4,
            azimuthUnitVector: CGVector(dx: 0, dy: 1)
        )
        #expect(down45 == (0, 45))

        let nanTilt = StylusInput.tiltDegrees(
            altitude: .nan,
            azimuthUnitVector: CGVector(dx: 1, dy: 0)
        )
        #expect(nanTilt == (0, 0))

        #expect(StylusInput.normalizeTwist(rollRadians: 0) == 0)
        #expect(StylusInput.normalizeTwist(rollRadians: -.pi / 2) == 270)
        #expect(StylusInput.normalizeTwist(rollRadians: 2 * .pi) == 0)
        #expect(StylusInput.normalizeTwist(rollRadians: .infinity) == 0)
    }

    @Test func stylusReceiverEventsAndDoubleClick() throws {
        let receiver = StylusReceiver()
        var batches: [[StylusEvent]] = []
        receiver.onEvents = { batches.append($0) }

        let bounds = CGRect(x: 1920, y: 0, width: 1000, height: 500)
        let start = ContinuousClock.now

        func send(_ input: StylusInput, at instant: ContinuousClock.Instant) throws {
            let payload = try #require(input.serialize())
            let message = StreamMessage(
                type: .stylusInput,
                flags: [],
                sequenceNumber: 1,
                timestamp: 1000,
                payload: payload
            )
            #expect(receiver.receive(message, displayBounds: bounds, now: instant))
        }

        // 1. Enter proximity + hover move at center
        try send(
            StylusInput(
                flags: [.inRange],
                x: TouchInput.maxCoordinate,
                y: 0,
                pressure: 0,
                tiltX: 45,
                tiltY: -45,
                twist: 90
            ),
            at: start
        )
        #expect(batches.count == 1)
        #expect(batches[0].count == 2)
        if case .proximity(let entering, let isEraser, let loc) = batches[0][0] {
            #expect(entering && !isEraser)
            #expect(abs(loc.x - 2920) < 0.1 && abs(loc.y - 0) < 0.1)
        } else {
            Issue.record("Expected entering proximity")
        }
        if case .point(
            let kind,
            let loc,
            _,
            _,
            let pressure,
            let tiltX,
            let tiltY,
            let rotation,
            let buttons,
            _
        ) = batches[0][1] {
            #expect(kind == .move)
            #expect(abs(loc.x - 2920) < 0.1)
            #expect(pressure == 0)
            #expect(abs(tiltX - 0.5) < 0.001)
            #expect(abs(tiltY - 0.5) < 0.001)
            #expect(rotation == 90)
            #expect(buttons == 0)
        } else {
            Issue.record("Expected hover move point")
        }

        // 2. First tip down
        try send(
            StylusInput(
                flags: [.tip, .inRange],
                x: 0,
                y: TouchInput.maxCoordinate,
                pressure: 2048,
                tiltX: -45,
                tiltY: 45,
                twist: 180
            ),
            at: start.advanced(by: .milliseconds(50))
        )
        #expect(batches.count == 2)
        if case .point(
            let kind,
            let loc,
            _,
            _,
            let pressure,
            let tiltX,
            let tiltY,
            _,
            let buttons,
            let clickCount
        ) = batches[1][0] {
            #expect(kind == .down)
            #expect(abs(loc.x - 1920) < 0.1 && abs(loc.y - 500) < 0.1)
            #expect(abs(pressure - (2048.0 / 4095.0)) < 0.001)
            #expect(abs(tiltX - (-0.5)) < 0.001)
            #expect(abs(tiltY - (-0.5)) < 0.001)
            #expect(buttons == 1)
            #expect(clickCount == 1)
        } else {
            Issue.record("Expected down point")
        }

        // 3. Drag + Tip up + quick second tap (clickCount == 2)
        try send(
            StylusInput(
                flags: [.tip, .inRange, .barrelSwitch],
                x: 10,
                y: TouchInput.maxCoordinate,
                pressure: 4095,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start.advanced(by: .milliseconds(80))
        )
        if case .point(let kind, _, _, _, let pressure, _, _, _, let buttons, _) = batches[2][0] {
            #expect(kind == .drag)
            #expect(pressure == 1.0)
            #expect(buttons == 3)
        } else {
            Issue.record("Expected drag point")
        }

        try send(
            StylusInput(
                flags: [.inRange],
                x: 10,
                y: TouchInput.maxCoordinate,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start.advanced(by: .milliseconds(100))
        )
        if case .point(let kind, _, _, _, let pressure, _, _, _, _, _) = batches[3][0] {
            #expect(kind == .up)
            #expect(pressure == 0)
        } else {
            Issue.record("Expected up point")
        }

        try send(
            StylusInput(
                flags: [.tip, .inRange],
                x: 5,
                y: TouchInput.maxCoordinate,
                pressure: 100,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start.advanced(by: .milliseconds(150))
        )
        if case .point(let kind, _, _, _, _, _, _, _, _, let clickCount) = batches[4][0] {
            #expect(kind == .down)
            #expect(clickCount == 2)
        } else {
            Issue.record("Expected second tap with clickCount 2")
        }

        // 4. Release while tip down emits .up + leave proximity
        receiver.release(displayBounds: bounds)
        #expect(!receiver.isInRange)
        #expect(!receiver.isTipDown)
        #expect(batches.count == 6)
        #expect(batches[5].count == 2)
        if case .point(let kind, _, _, _, _, _, _, _, _, _) = batches[5][0],
            case .proximity(let entering, _, _) = batches[5][1]
        {
            #expect(kind == .up)
            #expect(!entering)
        } else {
            Issue.record("Expected release .up + leave proximity")
        }
    }

    @Test func eraserToggleAndBarrelRightClick() throws {
        let receiver = StylusReceiver()
        var batches: [[StylusEvent]] = []
        receiver.onEvents = { batches.append($0) }

        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 500)
        let start = ContinuousClock.now

        func send(_ input: StylusInput, at instant: ContinuousClock.Instant) throws {
            let payload = try #require(input.serialize())
            let message = StreamMessage(
                type: .stylusInput,
                flags: [],
                sequenceNumber: 1,
                timestamp: 1000,
                payload: payload
            )
            #expect(receiver.receive(message, displayBounds: bounds, now: instant))
        }

        // Hover in pen mode
        try send(
            StylusInput(
                flags: [.inRange],
                x: 1000,
                y: 1000,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start
        )
        // Toggle eraser while hovering -> leave pen proximity, enter eraser proximity, move
        try send(
            StylusInput(
                flags: [.inRange, .eraser],
                x: 1000,
                y: 1000,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start.advanced(by: .milliseconds(20))
        )
        #expect(batches[1].count == 3)
        if case .proximity(let leaving, let wasEraser, _) = batches[1][0],
            case .proximity(let entering, let nowEraser, _) = batches[1][1]
        {
            #expect(!leaving && !wasEraser)
            #expect(entering && nowEraser)
        } else {
            Issue.record("Expected eraser proximity switch")
        }

        // Press barrel switch (squeeze) -> rightDown, move -> rightDrag, release -> rightUp
        try send(
            StylusInput(
                flags: [.inRange, .eraser, .barrelSwitch],
                x: 1000,
                y: 1000,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start.advanced(by: .milliseconds(40))
        )
        if case .point(let kind, _, _, _, _, _, _, _, let buttons, _) = batches[2][0] {
            #expect(kind == .rightDown)
            #expect(buttons == 2)
        } else {
            Issue.record("Expected rightDown on barrel press")
        }

        try send(
            StylusInput(
                flags: [.inRange, .eraser, .barrelSwitch],
                x: 1500,
                y: 1000,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start.advanced(by: .milliseconds(60))
        )
        if case .point(let kind, _, _, _, _, _, _, _, _, _) = batches[3][0] {
            #expect(kind == .rightDrag)
        } else {
            Issue.record("Expected rightDrag while barrel held")
        }

        // Release while barrel held -> rightUp + leave proximity
        receiver.release(displayBounds: bounds)
        #expect(!receiver.isBarrelPressed)
        #expect(!receiver.isInRange)
        #expect(batches[4].count == 2)
        if case .point(let kind, _, _, _, _, _, _, _, _, _) = batches[4][0],
            case .proximity(let entering, let isEraser, _) = batches[4][1]
        {
            #expect(kind == .rightUp)
            #expect(!entering && isEraser)
        } else {
            Issue.record("Expected release rightUp + leave proximity")
        }

        // Re-enter as eraser, leave via empty flags (must leave as eraser, not pen), then toggle back to pen
        try send(
            StylusInput(
                flags: [.inRange, .eraser],
                x: 1000,
                y: 1000,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start.advanced(by: .milliseconds(80))
        )
        try send(
            StylusInput(
                flags: [],
                x: 1000,
                y: 1000,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start.advanced(by: .milliseconds(100))
        )
        if case .proximity(let entering, let wasEraser, _) = batches[6][0] {
            #expect(!entering && wasEraser)
        } else {
            Issue.record("Expected leave proximity as eraser")
        }

        // Enter as pen again
        try send(
            StylusInput(
                flags: [.inRange],
                x: 1000,
                y: 1000,
                pressure: 0,
                tiltX: 0,
                tiltY: 0,
                twist: 0
            ),
            at: start.advanced(by: .milliseconds(120))
        )
        if case .proximity(let entering, let isEraser, _) = batches[7][0] {
            #expect(entering && !isEraser)
        } else {
            Issue.record("Expected re-enter proximity as pen")
        }
    }
}
