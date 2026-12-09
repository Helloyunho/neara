//
//  StylusReceiver.swift
//  neara Server
//
//  Created by Helloyunho on 12/6/26.
//

import CoreGraphics
import Foundation
import os

@MainActor final class StylusReceiver {
    // MARK: - Private Properties

    private var lastLocation: CGPoint?
    private var clickTracker = PointerClickTracker()

    // MARK: - Properties

    private(set) var isInRange = false
    private(set) var isTipDown = false
    private(set) var isBarrelPressed = false
    private(set) var isEraser = false

    private(set) var lastInput: StylusInput?
    var onEvents: (([StylusEvent]) -> Void)?

    // MARK: - Methods

    @discardableResult func receive(
        _ message: StreamMessage, displayBounds: CGRect,
        now: ContinuousClock.Instant = ContinuousClock.now
    ) -> Bool {
        guard message.type == .stylusInput, let input = StylusInput.deserialize(message.payload),
            displayBounds.width > 0, displayBounds.height > 0, let handler = onEvents
        else { return false }

        let maxCoord = Double(TouchInput.maxCoordinate)
        let location = CGPoint(
            x: displayBounds.minX + (Double(input.x) / maxCoord) * displayBounds.width,
            y: displayBounds.minY + (Double(input.y) / maxCoord) * displayBounds.height)

        let wasInRange = isInRange
        let wasTipDown = isTipDown
        let wasBarrelPressed = isBarrelPressed
        let wasEraser = isEraser

        let nowInRange = input.flags.contains(.inRange)
        let nowTipDown = input.flags.contains(.tip)
        let nowBarrelPressed = input.flags.contains(.barrelSwitch)
        let nowEraser = input.flags.contains(.eraser)

        let pressure = Double(input.pressure) / Double(StylusInput.maxPressure)
        let tiltX = Double(input.tiltX) / 90.0
        // Negate tiltY to match Cocoa/Quartz +Y up tablet coordinate convention.
        let tiltY = -Double(input.tiltY) / 90.0
        let rotation = Double(input.twist)
        let buttons = Int64((nowTipDown ? 1 : 0) | (input.flags.contains(.barrelSwitch) ? 2 : 0))

        var events: [StylusEvent] = []

        if !wasInRange && nowInRange {
            events.append(.proximity(entering: true, isEraser: nowEraser, location: location))
        } else if wasInRange && nowInRange && wasEraser != nowEraser {
            events.append(.proximity(entering: false, isEraser: wasEraser, location: location))
            events.append(.proximity(entering: true, isEraser: nowEraser, location: location))
        }

        var emittedPoint = false

        if nowTipDown && !wasTipDown {
            let clickCount = clickTracker.recordDown(at: location, now: now)

            NearaLog.input.debug(
                "Stylus tip down: p=\(input.pressure, privacy: .public) tilt=(\(input.tiltX, privacy: .public),\(input.tiltY, privacy: .public)) twist=\(input.twist, privacy: .public)"
            )

            events.append(
                .point(
                    kind: .down, location: location, rawX: input.x, rawY: input.y,
                    pressure: pressure, tiltX: tiltX, tiltY: tiltY, rotation: rotation,
                    buttons: buttons, clickCount: clickCount))
            emittedPoint = true
        } else if nowTipDown && wasTipDown {
            events.append(
                .point(
                    kind: .drag, location: location, rawX: input.x, rawY: input.y,
                    pressure: pressure, tiltX: tiltX, tiltY: tiltY, rotation: rotation,
                    buttons: buttons, clickCount: clickTracker.clickCount))
            emittedPoint = true
        } else if !nowTipDown && wasTipDown {
            events.append(
                .point(
                    kind: .up, location: location, rawX: input.x, rawY: input.y, pressure: 0,
                    tiltX: tiltX, tiltY: tiltY, rotation: rotation, buttons: buttons,
                    clickCount: clickTracker.clickCount))
            emittedPoint = true
        }

        if nowBarrelPressed && !wasBarrelPressed {
            events.append(
                .point(
                    kind: .rightDown, location: location, rawX: input.x, rawY: input.y,
                    pressure: pressure, tiltX: tiltX, tiltY: tiltY, rotation: rotation,
                    buttons: buttons, clickCount: 1))
            emittedPoint = true
        } else if !nowBarrelPressed && wasBarrelPressed {
            events.append(
                .point(
                    kind: .rightUp, location: location, rawX: input.x, rawY: input.y,
                    pressure: pressure, tiltX: tiltX, tiltY: tiltY, rotation: rotation,
                    buttons: buttons, clickCount: 1))
            emittedPoint = true
        } else if nowBarrelPressed && !nowTipDown {
            events.append(
                .point(
                    kind: .rightDrag, location: location, rawX: input.x, rawY: input.y, pressure: 0,
                    tiltX: tiltX, tiltY: tiltY, rotation: rotation, buttons: buttons, clickCount: 1)
            )
            emittedPoint = true
        }

        if !emittedPoint && nowInRange {
            events.append(
                .point(
                    kind: .move, location: location, rawX: input.x, rawY: input.y, pressure: 0,
                    tiltX: tiltX, tiltY: tiltY, rotation: rotation, buttons: buttons, clickCount: 0)
            )
        }

        if wasInRange && !nowInRange {
            events.append(.proximity(entering: false, isEraser: wasEraser, location: location))
        }

        isInRange = nowInRange
        isTipDown = nowTipDown
        isBarrelPressed = nowInRange ? nowBarrelPressed : false
        isEraser = nowInRange ? nowEraser : false
        lastInput = nowInRange ? input : nil
        lastLocation = nowInRange ? location : nil

        if !events.isEmpty { handler(events) }

        return true
    }

    func release(displayBounds: CGRect = .zero) {
        guard isTipDown || isBarrelPressed || isInRange else {
            isEraser = false
            lastInput = nil
            lastLocation = nil
            return
        }

        let location = lastLocation ?? CGPoint(x: displayBounds.midX, y: displayBounds.midY)
        let rawX = lastInput?.x ?? 0
        let rawY = lastInput?.y ?? 0
        let tiltX = lastInput.map { Double($0.tiltX) / 90.0 } ?? 0
        let tiltY = lastInput.map { -Double($0.tiltY) / 90.0 } ?? 0
        let rotation = lastInput.map { Double($0.twist) } ?? 0

        var events: [StylusEvent] = []
        if isTipDown {
            events.append(
                .point(
                    kind: .up, location: location, rawX: rawX, rawY: rawY, pressure: 0,
                    tiltX: tiltX, tiltY: tiltY, rotation: rotation, buttons: 0,
                    clickCount: clickTracker.clickCount))
        }
        if isBarrelPressed {
            events.append(
                .point(
                    kind: .rightUp, location: location, rawX: rawX, rawY: rawY, pressure: 0,
                    tiltX: tiltX, tiltY: tiltY, rotation: rotation, buttons: 0, clickCount: 1))
        }
        if isInRange {
            events.append(.proximity(entering: false, isEraser: isEraser, location: location))
        }

        isInRange = false
        isTipDown = false
        isBarrelPressed = false
        isEraser = false
        lastInput = nil
        lastLocation = nil

        if !events.isEmpty { onEvents?(events) }
    }
}
