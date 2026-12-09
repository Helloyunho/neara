//
//  PointerClickTracker.swift
//  neara Server
//
//  Created by Helloyunho on 12/6/26.
//

import CoreGraphics
import Foundation

struct PointerClickTracker {
    private static let multiClickInterval: Duration = .milliseconds(500)
    private static let multiClickDistanceThreshold: Double = 10.0

    private var lastDownAt: ContinuousClock.Instant?
    private var lastDownLocation: CGPoint?

    private(set) var clickCount: Int64 = 1

    @discardableResult mutating func recordDown(at location: CGPoint, now: ContinuousClock.Instant)
        -> Int64
    {
        if let prevAt = lastDownAt, let prevLoc = lastDownLocation,
            prevAt.duration(to: now) <= Self.multiClickInterval,
            hypot(location.x - prevLoc.x, location.y - prevLoc.y)
                <= Self.multiClickDistanceThreshold
        {
            clickCount = min(clickCount + 1, 3)
        } else {
            clickCount = 1
        }
        lastDownAt = now
        lastDownLocation = location
        return clickCount
    }
}
