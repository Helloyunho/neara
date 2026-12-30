//
//  AdaptiveBitrateController.swift
//  neara
//
//  Created by Helloyunho on 12/4/26.
//
//  Adaptive bitrate. Starts by climbing fast until the link first
//  pushes back, then probes gently. Pushback is either rising queuing
//  delay reported by the iPad (early, before anything is lost) or
//  frames the send budget had to drop (late, the queue is already full).
//

import Foundation

nonisolated struct AdaptiveBitrateController: Equatable, Sendable {
    // MARK: - Types

    /// What the link did during one tick.
    nonisolated struct Observation: Equatable, Sendable {
        /// Frames the send budget dropped.
        var droppedFrames: UInt64 = 0

        /// Smallest queuing delay the iPad reported, nil when no report arrived.
        var queuingDelayMicros: UInt64?
    }

    // MARK: - Private Properties

    private var inStartup = true
    private var holdTicks = 0
    private var cleanTicks = 0

    // MARK: - Properties

    static let minimumBitRate = 1_000_000
    static let maximumBitRate = 12_000_000
    static let initialBitRate = 8_000_000

    /// How often `tick` is meant to be called.
    static let tickInterval: Duration = .milliseconds(250)

    /// Cut when frames were dropped: the queue already overflowed.
    static let dropDecreaseFactor = 0.7

    /// Cut when delay is building but nothing was lost yet.
    static let delayDecreaseFactor = 0.85

    /// Growth per clean tick until the link first pushes back.
    static let startupIncreaseFactor = 1.25

    /// Growth after `cleanTicksBeforeIncrease` clean ticks once settled.
    static let steadyIncreaseFactor = 1.08

    /// Clean ticks between gentle increases once settled.
    static let cleanTicksBeforeIncrease = 4

    /// Ticks without increases after any cut, so the queue can drain
    /// before probing again.
    static let holdTicksAfterDecrease = 4

    /// Queuing delay at which the link counts as overused.
    static let overuseDelayMicros: UInt64 = 40_000

    /// Queuing delay below which the link counts as underused.
    /// Between the two thresholds the rate holds.
    static let underuseDelayMicros: UInt64 = 12_000

    let maximumBitRate: Int

    private(set) var targetBitRate: Int

    // MARK: - Private Methods

    private mutating func decrease(by factor: Double) {
        inStartup = false
        cleanTicks = 0
        holdTicks = Self.holdTicksAfterDecrease
        targetBitRate = max(Self.minimumBitRate, Int(Double(targetBitRate) * factor))
    }

    // MARK: - Initialization

    init(maximumBitRate: Int = Self.maximumBitRate) {
        let clampedMax = max(Self.minimumBitRate, maximumBitRate)
        self.maximumBitRate = clampedMax
        self.targetBitRate = min(Self.initialBitRate, clampedMax)
    }

    // MARK: - Methods

    /// One step, every `tickInterval`. Returns the new target when it
    /// changes, nil otherwise.
    mutating func tick(_ observation: Observation) -> Int? {
        let previous = targetBitRate
        let delay = observation.queuingDelayMicros ?? 0

        if observation.droppedFrames > 0 {
            decrease(by: Self.dropDecreaseFactor)
        } else if delay >= Self.overuseDelayMicros {
            decrease(by: Self.delayDecreaseFactor)
        } else if holdTicks > 0 {
            holdTicks -= 1
        } else if delay > Self.underuseDelayMicros {
            cleanTicks = 0
        } else if inStartup {
            targetBitRate = min(
                maximumBitRate, Int(Double(targetBitRate) * Self.startupIncreaseFactor))
        } else {
            cleanTicks += 1

            if cleanTicks >= Self.cleanTicksBeforeIncrease {
                cleanTicks = 0
                targetBitRate = min(
                    maximumBitRate, Int(Double(targetBitRate) * Self.steadyIncreaseFactor))
            }
        }

        return targetBitRate == previous ? nil : targetBitRate
    }

    /// Drop-only step, for callers without delay reports.
    mutating func tick(droppedFrames: UInt64) -> Int? {
        tick(Observation(droppedFrames: droppedFrames))
    }
}

enum BitratePolicy {
    static func controller(for preference: BitratePreference, ceiling: Int)
        -> AdaptiveBitrateController?
    {
        switch preference {
        case .auto:
            return AdaptiveBitrateController(
                maximumBitRate: max(AdaptiveBitrateController.minimumBitRate, ceiling))

        case .fixed: return nil
        }
    }

    static func fixedRate(for preference: BitratePreference, ceiling: Int) -> Int? {
        switch preference {
        case .auto: return nil

        case .fixed(let megabitsPerSecond):
            let requested = max(1, megabitsPerSecond) * 1_000_000
            let clampedCeiling = max(AdaptiveBitrateController.minimumBitRate, ceiling)
            return min(requested, clampedCeiling)
        }
    }

    static func effectiveMaximumBitRate(for preference: BitratePreference, ceiling: Int) -> Int {
        if let fixed = fixedRate(for: preference, ceiling: ceiling) { return fixed }

        return max(AdaptiveBitrateController.minimumBitRate, ceiling)
    }
}
