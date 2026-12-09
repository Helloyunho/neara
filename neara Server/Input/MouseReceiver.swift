//
//  MouseReceiver.swift
//  neara Server
//
//  Created by Helloyunho on 12/6/26.
//

import CoreGraphics
import Foundation

@MainActor final class MouseReceiver {
    // MARK: - Private Properties

    private var lastLocation: CGPoint?
    private var clickTracker = PointerClickTracker()

    // MARK: - Properties

    private(set) var isLeftPressed = false
    private(set) var isRightPressed = false
    private(set) var isMiddlePressed = false
    var onEvents: (([MouseEvent]) -> Void)?

    // MARK: - Methods

    @discardableResult func receive(
        _ message: StreamMessage, displayBounds: CGRect,
        now: ContinuousClock.Instant = ContinuousClock.now
    ) -> Bool {
        guard message.type == .mouseInput, let input = MouseInput.deserialize(message.payload),
            displayBounds.width > 0, displayBounds.height > 0, let handler = onEvents
        else { return false }

        let maxCoord = Double(TouchInput.maxCoordinate)
        let maxX = max(displayBounds.minX, displayBounds.maxX - 1)
        let maxY = max(displayBounds.minY, displayBounds.maxY - 1)
        let location = CGPoint(
            x: min(maxX, displayBounds.minX + (Double(input.x) / maxCoord) * displayBounds.width),
            y: min(maxY, displayBounds.minY + (Double(input.y) / maxCoord) * displayBounds.height))

        let wasLeft = isLeftPressed
        let wasRight = isRightPressed
        let wasMiddle = isMiddlePressed

        let nowLeft = input.flags.contains(.leftButton)
        let nowRight = input.flags.contains(.rightButton)
        let nowMiddle = input.flags.contains(.middleButton)
        let hasScroll = input.flags.contains(.hasScroll)

        var events: [MouseEvent] = []
        var emittedPointer = false

        if nowLeft && !wasLeft {
            let clickCount = clickTracker.recordDown(at: location, now: now)
            events.append(.pointer(kind: .leftDown, location: location, clickCount: clickCount))
            emittedPointer = true
        } else if !nowLeft && wasLeft {
            events.append(
                .pointer(kind: .leftUp, location: location, clickCount: clickTracker.clickCount))
            emittedPointer = true
        }

        if nowRight && !wasRight {
            events.append(.pointer(kind: .rightDown, location: location, clickCount: 1))
            emittedPointer = true
        } else if !nowRight && wasRight {
            events.append(.pointer(kind: .rightUp, location: location, clickCount: 1))
            emittedPointer = true
        }

        if nowMiddle && !wasMiddle {
            events.append(.pointer(kind: .middleDown, location: location, clickCount: 1))
            emittedPointer = true
        } else if !nowMiddle && wasMiddle {
            events.append(.pointer(kind: .middleUp, location: location, clickCount: 1))
            emittedPointer = true
        }

        if !emittedPointer && !hasScroll {
            if nowLeft {
                events.append(
                    .pointer(
                        kind: .leftDrag, location: location, clickCount: clickTracker.clickCount))
            } else if nowRight {
                events.append(.pointer(kind: .rightDrag, location: location, clickCount: 1))
            } else if nowMiddle {
                events.append(.pointer(kind: .middleDrag, location: location, clickCount: 1))
            } else {
                events.append(.pointer(kind: .move, location: location, clickCount: 0))
            }
        }

        if hasScroll && (input.scrollX != 0 || input.scrollY != 0) {
            events.append(
                .scroll(
                    location: location, deltaX: Int32(input.scrollX), deltaY: Int32(input.scrollY),
                    isContinuous: input.flags.contains(.scrollContinuous)))
        }

        isLeftPressed = nowLeft
        isRightPressed = nowRight
        isMiddlePressed = nowMiddle
        lastLocation = location

        if !events.isEmpty { handler(events) }

        return true
    }

    func release(displayBounds: CGRect = .zero) {
        guard isLeftPressed || isRightPressed || isMiddlePressed else { return }

        let location = lastLocation ?? CGPoint(x: displayBounds.midX, y: displayBounds.midY)

        var events: [MouseEvent] = []
        if isLeftPressed {
            events.append(
                .pointer(kind: .leftUp, location: location, clickCount: clickTracker.clickCount))
        }
        if isRightPressed {
            events.append(.pointer(kind: .rightUp, location: location, clickCount: 1))
        }
        if isMiddlePressed {
            events.append(.pointer(kind: .middleUp, location: location, clickCount: 1))
        }

        isLeftPressed = false
        isRightPressed = false
        isMiddlePressed = false

        if !events.isEmpty { onEvents?(events) }
    }
}
