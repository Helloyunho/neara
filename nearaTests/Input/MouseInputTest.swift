//
//  MouseInputTest.swift
//  nearaTests
//

import CoreGraphics
import Foundation
import Testing

@testable import neara_Server

struct MouseInputTest {
    @Test func roundTripSerialization() throws {
        let samples: [MouseInput] = [
            MouseInput(flags: [], x: 0, y: 0, scrollX: 0, scrollY: 0),
            MouseInput(flags: [.leftButton], x: 16384, y: 8192, scrollX: 0, scrollY: 0),
            MouseInput(
                flags: [.rightButton, .middleButton],
                x: TouchInput.maxCoordinate,
                y: TouchInput.maxCoordinate,
                scrollX: 0,
                scrollY: 0
            ),
            MouseInput(
                flags: [.hasScroll, .scrollContinuous],
                x: 1000,
                y: 2000,
                scrollX: -42,
                scrollY: 120
            ),
            MouseInput(
                flags: [.hasScroll],
                x: 1000,
                y: 2000,
                scrollX: 0,
                scrollY: -15
            ),
        ]

        for sample in samples {
            let data = try #require(sample.serialize())
            #expect(data.count == MouseInput.payloadSize)
            #expect(MouseInput.deserialize(data) == sample)
        }
    }

    @Test func invalidInputsRejected() {
        // Unknown flag bit
        #expect(
            MouseInput(
                flags: MouseFlags(rawValue: 1 << 7),
                x: 0,
                y: 0,
                scrollX: 0,
                scrollY: 0
            ).serialize() == nil
        )
        // Out of range coordinate
        #expect(
            MouseInput(
                flags: [],
                x: TouchInput.maxCoordinate + 1,
                y: 0,
                scrollX: 0,
                scrollY: 0
            ).serialize() == nil
        )
        // Scroll delta without hasScroll flag
        #expect(
            MouseInput(
                flags: [],
                x: 0,
                y: 0,
                scrollX: 0,
                scrollY: 10
            ).serialize() == nil
        )
        // scrollContinuous without hasScroll
        #expect(
            MouseInput(
                flags: [.scrollContinuous],
                x: 0,
                y: 0,
                scrollX: 0,
                scrollY: 0
            ).serialize() == nil
        )
        // Truncated payload
        #expect(MouseInput.deserialize(Data([0, 0, 0])) == nil)
    }

    @Test @MainActor func mouseReceiverClicksScrollAndRelease() throws {
        let receiver = MouseReceiver()
        var batches: [[MouseEvent]] = []
        receiver.onEvents = { batches.append($0) }

        let bounds = CGRect(x: 1920, y: 0, width: 1000, height: 500)
        let start = ContinuousClock.now

        func send(_ input: MouseInput, at instant: ContinuousClock.Instant) throws {
            let payload = try #require(input.serialize())
            let message = StreamMessage(
                type: .mouseInput,
                flags: [],
                sequenceNumber: 1,
                timestamp: 1000,
                payload: payload
            )
            #expect(receiver.receive(message, displayBounds: bounds, now: instant))
        }

        // Hover move
        try send(MouseInput(flags: [], x: 0, y: 0, scrollX: 0, scrollY: 0), at: start)
        #expect(batches.count == 1)
        if case .pointer(let kind, let loc, let clickCount) = batches[0][0] {
            #expect(kind == .move)
            #expect(abs(loc.x - 1920) < 0.1 && abs(loc.y - 0) < 0.1)
            #expect(clickCount == 0)
        } else {
            Issue.record("Expected move event")
        }

        // Left down -> drag -> up -> quick second click (double click)
        try send(
            MouseInput(flags: [.leftButton], x: 100, y: 100, scrollX: 0, scrollY: 0),
            at: start.advanced(by: .milliseconds(20))
        )
        try send(
            MouseInput(flags: [.leftButton], x: 200, y: 100, scrollX: 0, scrollY: 0),
            at: start.advanced(by: .milliseconds(40))
        )
        try send(
            MouseInput(flags: [], x: 200, y: 100, scrollX: 0, scrollY: 0),
            at: start.advanced(by: .milliseconds(60))
        )
        try send(
            MouseInput(flags: [.leftButton], x: 105, y: 105, scrollX: 0, scrollY: 0),
            at: start.advanced(by: .milliseconds(120))
        )
        if case .pointer(let k1, _, let c1) = batches[1][0],
            case .pointer(let k2, _, _) = batches[2][0],
            case .pointer(let k3, _, _) = batches[3][0],
            case .pointer(let k4, _, let c4) = batches[4][0]
        {
            #expect(k1 == .leftDown && c1 == 1)
            #expect(k2 == .leftDrag)
            #expect(k3 == .leftUp)
            #expect(k4 == .leftDown && c4 == 2)
        } else {
            Issue.record("Expected left click/drag/up/double-click sequence")
        }

        // Scroll event (continuous)
        try send(
            MouseInput(
                flags: [.leftButton, .hasScroll, .scrollContinuous],
                x: 105,
                y: 105,
                scrollX: -10,
                scrollY: 25
            ),
            at: start.advanced(by: .milliseconds(140))
        )
        if case .scroll(_, let dx, let dy, let continuous) = batches[5][0] {
            #expect(dx == -10 && dy == 25 && continuous)
        } else {
            Issue.record("Expected scroll event")
        }

        // Press right + middle, then release() -> leftUp, rightUp, middleUp
        try send(
            MouseInput(
                flags: [.leftButton, .rightButton, .middleButton],
                x: 105,
                y: 105,
                scrollX: 0,
                scrollY: 0
            ),
            at: start.advanced(by: .milliseconds(160))
        )
        receiver.release(displayBounds: bounds)
        #expect(!receiver.isLeftPressed && !receiver.isRightPressed && !receiver.isMiddlePressed)
        #expect(batches[7].count == 3)
    }
}
