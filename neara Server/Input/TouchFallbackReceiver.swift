//
//  TouchFallbackReceiver.swift
//  neara Server
//
//  Created by Helloyunho on 12/7/26.
//

import CoreGraphics
import Foundation

/// Translates `TouchInput` snapshots into `MouseEvent`s when CoreHID virtual
/// touchscreen is unavailable (e.g., builds without the restricted HID entitlement).
///
/// - 1 finger: left click, drag, and multi-click
/// - 2 fingers: smooth pixel scroll (vertical & horizontal), or quick 2-finger tap for right-click
@MainActor final class TouchFallbackReceiver {
    // MARK: - Private Properties

    private static let twoFingerScrollThreshold: Double = 6.0
    private static let twoFingerTapMaxDuration: Duration = .milliseconds(350)

    private var clickTracker = PointerClickTracker()
    private var isLeftDown = false
    private var lastLocation: CGPoint?
    private var isTwoFingerActive = false
    private var twoFingerStartMidpoint: CGPoint?
    private var lastTwoFingerMidpoint: CGPoint?
    private var twoFingerStartedAt: ContinuousClock.Instant?
    private var twoFingerDidScroll = false

    // MARK: - Private Methods

    private func mapPoint(_ contact: NormalizedTouchContact, in bounds: CGRect) -> CGPoint {
        let maxCoord = Double(TouchInput.maxCoordinate)
        return CGPoint(
            x: bounds.minX + (Double(contact.x) / maxCoord) * bounds.width,
            y: bounds.minY + (Double(contact.y) / maxCoord) * bounds.height)
    }

    private func resetTwoFingerState() {
        isTwoFingerActive = false
        twoFingerStartMidpoint = nil
        lastTwoFingerMidpoint = nil
        twoFingerStartedAt = nil
        twoFingerDidScroll = false
    }

    // MARK: - Properties

    var onEvents: (([MouseEvent]) -> Void)?

    // MARK: - Methods

    @discardableResult func receive(
        _ message: StreamMessage, displayBounds: CGRect,
        now: ContinuousClock.Instant = ContinuousClock.now
    ) -> Bool {
        guard message.type == .touchInput, let input = TouchInput.deserialize(message.payload),
            displayBounds.width > 0, displayBounds.height > 0, let handler = onEvents
        else { return false }

        let active = input.contacts.filter(\.isTouching)
        var events: [MouseEvent] = []

        switch active.count {
        case 0:
            if isLeftDown {
                let loc =
                    lastLocation
                    ?? CGPoint(x: displayBounds.midX, y: displayBounds.midY)
                events.append(
                    .pointer(kind: .leftUp, location: loc, clickCount: clickTracker.clickCount))
                isLeftDown = false
            }

            if isTwoFingerActive {
                if !twoFingerDidScroll,
                    let startedAt = twoFingerStartedAt,
                    startedAt.duration(to: now) <= Self.twoFingerTapMaxDuration,
                    let loc = lastTwoFingerMidpoint ?? twoFingerStartMidpoint
                {
                    events.append(.pointer(kind: .rightDown, location: loc, clickCount: 1))
                    events.append(.pointer(kind: .rightUp, location: loc, clickCount: 1))
                }
                resetTwoFingerState()
            }

        case 1:
            let loc = mapPoint(active[0], in: displayBounds)
            lastLocation = loc

            if isTwoFingerActive {
                // Transitioned from 2 fingers down to 1: keep waiting for full lift
                // without starting an accidental left-drag.
                break
            }

            if !isLeftDown {
                let count = clickTracker.recordDown(at: loc, now: now)
                isLeftDown = true
                events.append(.pointer(kind: .leftDown, location: loc, clickCount: count))
            } else {
                events.append(
                    .pointer(kind: .leftDrag, location: loc, clickCount: clickTracker.clickCount))
            }

        default:
            let p0 = mapPoint(active[0], in: displayBounds)
            let p1 = mapPoint(active[1], in: displayBounds)
            let mid = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)
            lastLocation = mid

            if isLeftDown {
                events.append(
                    .pointer(kind: .leftUp, location: mid, clickCount: clickTracker.clickCount))
                isLeftDown = false
            }

            if !isTwoFingerActive {
                isTwoFingerActive = true
                twoFingerStartMidpoint = mid
                lastTwoFingerMidpoint = mid
                twoFingerStartedAt = now
                twoFingerDidScroll = false
            } else if let prev = lastTwoFingerMidpoint, let start = twoFingerStartMidpoint {
                let dx = mid.x - prev.x
                let dy = mid.y - prev.y
                if !twoFingerDidScroll
                    && hypot(mid.x - start.x, mid.y - start.y) >= Self.twoFingerScrollThreshold
                {
                    twoFingerDidScroll = true
                }
                if twoFingerDidScroll {
                    let scrollX = Int32(dx.rounded())
                    let scrollY = Int32(dy.rounded())
                    if scrollX != 0 || scrollY != 0 {
                        events.append(
                            .scroll(
                                location: mid, deltaX: scrollX, deltaY: scrollY, isContinuous: true)
                        )
                    }
                }
                lastTwoFingerMidpoint = mid
            }
        }

        if !events.isEmpty { handler(events) }
        return true
    }

    func release(displayBounds: CGRect = .zero) {
        var events: [MouseEvent] = []
        if isLeftDown {
            let loc = lastLocation ?? CGPoint(x: displayBounds.midX, y: displayBounds.midY)
            events.append(
                .pointer(kind: .leftUp, location: loc, clickCount: clickTracker.clickCount))
            isLeftDown = false
        }
        resetTwoFingerState()
        if !events.isEmpty { onEvents?(events) }
    }
}
