//
//  TouchFallbackTest.swift
//  nearaTests
//

import CoreGraphics
import Foundation
import Testing

@testable import neara_Server

struct TouchFallbackTest {
    @Test @MainActor func singleFingerTapDragAndDoubleClick() throws {
        let receiver = TouchFallbackReceiver()
        var batches: [[MouseEvent]] = []
        receiver.onEvents = { batches.append($0) }

        let bounds = CGRect(x: 1920, y: 0, width: 1000, height: 500)
        let start = ContinuousClock.now

        func send(_ contacts: [NormalizedTouchContact], at instant: ContinuousClock.Instant) throws
        {
            let payload = try #require(TouchInput(contacts: contacts).serialize())
            let msg = StreamMessage(
                type: .touchInput, flags: [], sequenceNumber: 1, timestamp: 0, payload: payload)
            #expect(receiver.receive(msg, displayBounds: bounds, now: instant))
        }

        // 1-finger down -> drag -> up -> quick second tap (double-click)
        try send([NormalizedTouchContact(id: 0, x: 0, y: 0, isTouching: true)], at: start)
        try send(
            [NormalizedTouchContact(id: 0, x: 100, y: 0, isTouching: true)],
            at: start.advanced(by: .milliseconds(20)))
        try send(
            [NormalizedTouchContact(id: 0, x: 100, y: 0, isTouching: false)],
            at: start.advanced(by: .milliseconds(40)))
        try send(
            [NormalizedTouchContact(id: 0, x: 10, y: 0, isTouching: true)],
            at: start.advanced(by: .milliseconds(100)))

        #expect(batches.count == 4)
        if case .pointer(let k1, _, let c1) = batches[0][0],
            case .pointer(let k2, _, _) = batches[1][0],
            case .pointer(let k3, _, _) = batches[2][0],
            case .pointer(let k4, _, let c4) = batches[3][0]
        {
            #expect(k1 == .leftDown && c1 == 1)
            #expect(k2 == .leftDrag)
            #expect(k3 == .leftUp)
            #expect(k4 == .leftDown && c4 == 2)
        } else {
            Issue.record("Expected leftDown/leftDrag/leftUp/doubleClick sequence")
        }

        // Release while held -> leftUp
        receiver.release(displayBounds: bounds)
        #expect(batches.count == 5)
        if case .pointer(let kind, _, _) = batches[4][0] {
            #expect(kind == .leftUp)
        } else {
            Issue.record("Expected leftUp on release")
        }
    }

    @Test @MainActor func twoFingerScrollAndRightClickTap() throws {
        let receiver = TouchFallbackReceiver()
        var batches: [[MouseEvent]] = []
        receiver.onEvents = { batches.append($0) }

        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let start = ContinuousClock.now

        func send(_ contacts: [NormalizedTouchContact], at instant: ContinuousClock.Instant) throws
        {
            let payload = try #require(TouchInput(contacts: contacts).serialize())
            let msg = StreamMessage(
                type: .touchInput, flags: [], sequenceNumber: 1, timestamp: 0, payload: payload)
            #expect(receiver.receive(msg, displayBounds: bounds, now: instant))
        }

        // Quick 2-finger tap -> rightDown + rightUp
        try send(
            [
                NormalizedTouchContact(id: 0, x: 10000, y: 10000, isTouching: true),
                NormalizedTouchContact(id: 1, x: 12000, y: 10000, isTouching: true),
            ], at: start)
        try send([], at: start.advanced(by: .milliseconds(80)))

        #expect(batches.count == 1)
        #expect(batches[0].count == 2)
        if case .pointer(let k1, _, _) = batches[0][0],
            case .pointer(let k2, _, _) = batches[0][1]
        {
            #expect(k1 == .rightDown && k2 == .rightUp)
        } else {
            Issue.record("Expected rightDown + rightUp for 2-finger tap")
        }

        // 2-finger drag -> continuous scroll
        let t2 = start.advanced(by: .milliseconds(500))
        try send(
            [
                NormalizedTouchContact(id: 0, x: 10000, y: 10000, isTouching: true),
                NormalizedTouchContact(id: 1, x: 12000, y: 10000, isTouching: true),
            ], at: t2)
        try send(
            [
                NormalizedTouchContact(id: 0, x: 10000, y: 12000, isTouching: true),
                NormalizedTouchContact(id: 1, x: 12000, y: 12000, isTouching: true),
            ], at: t2.advanced(by: .milliseconds(30)))
        try send([], at: t2.advanced(by: .milliseconds(60)))

        #expect(batches.count == 2)
        if case .scroll(_, let dx, let dy, let continuous) = batches[1][0] {
            #expect(dx == 0 && dy > 0 && continuous)
        } else {
            Issue.record("Expected continuous scroll event for 2-finger drag")
        }
    }

    @Test @MainActor func keyboardFallbackKeyCodeMapping() {
        #expect(CGEventKeyboardPoster.keyCode(forHIDUsage: 0x04) == 0x00)  // A
        #expect(CGEventKeyboardPoster.keyCode(forHIDUsage: 0x28) == 0x24)  // Return
        #expect(CGEventKeyboardPoster.keyCode(forHIDUsage: 0x29) == 0x35)  // Escape
        #expect(CGEventKeyboardPoster.keyCode(forHIDUsage: 0x52) == 0x7E)  // Up Arrow
        #expect(CGEventKeyboardPoster.keyCode(forHIDUsage: 0x3A) == 0x7A)  // F1
    }
}
