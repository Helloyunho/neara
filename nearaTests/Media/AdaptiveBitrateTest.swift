//
//  AdaptiveBitrateTest.swift
//  neara
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct AdaptiveBitrateTest {
    typealias ABR = AdaptiveBitrateController

    private static func clean(_ delayMs: UInt64? = 0) -> ABR.Observation {
        ABR.Observation(droppedFrames: 0, queuingDelayMicros: delayMs.map { $0 * 1000 })
    }

    @Test func startsAtInitialRate() {
        #expect(ABR().targetBitRate == ABR.initialBitRate)
        #expect(ABR(maximumBitRate: 2_000_000).targetBitRate == 2_000_000)
    }

    @Test func startupClimbsFastToTheCeiling() {
        var abr = ABR(maximumBitRate: 50_000_000)
        var ticks = 0

        while abr.targetBitRate < 50_000_000 && ticks < 100 {
            _ = abr.tick(Self.clean())
            ticks += 1
        }

        #expect(abr.targetBitRate == 50_000_000)
        // 8 to 50 Mbps at x1.25 per 250 ms tick: about 2 seconds.
        #expect(ticks <= 10)
        #expect(abr.tick(Self.clean()) == nil)
    }

    @Test func dropsCutHarderThanDelay() {
        var dropped = ABR()
        var delayed = ABR()

        let afterDrop = dropped.tick(ABR.Observation(droppedFrames: 3, queuingDelayMicros: 0))
        let afterDelay = delayed.tick(Self.clean(50))

        #expect(afterDrop == Int(Double(ABR.initialBitRate) * ABR.dropDecreaseFactor))
        #expect(afterDelay == Int(Double(ABR.initialBitRate) * ABR.delayDecreaseFactor))
    }

    @Test func holdsBetweenThresholds() {
        var abr = ABR()

        for _ in 0..<20 { #expect(abr.tick(Self.clean(20)) == nil) }
        #expect(abr.targetBitRate == ABR.initialBitRate)
    }

    @Test func probesGentlyAfterFirstPushback() {
        var abr = ABR()
        let cut = abr.tick(Self.clean(60))!

        // Hold while the queue drains.
        for _ in 0..<ABR.holdTicksAfterDecrease { #expect(abr.tick(Self.clean()) == nil) }

        // Then a small step every few clean ticks, not startup's fast climb.
        for _ in 0..<(ABR.cleanTicksBeforeIncrease - 1) { #expect(abr.tick(Self.clean()) == nil) }
        #expect(abr.tick(Self.clean()) == Int(Double(cut) * ABR.steadyIncreaseFactor))
    }

    @Test func staysWithinBounds() {
        var low = ABR()
        for _ in 0..<50 { _ = low.tick(droppedFrames: 5) }
        #expect(low.targetBitRate == ABR.minimumBitRate)
        #expect(low.tick(droppedFrames: 5) == nil)

        var high = ABR()
        for _ in 0..<400 { _ = high.tick(Self.clean()) }
        #expect(high.targetBitRate == ABR.maximumBitRate)
    }

    @Test func missingDelayReportsCountAsClean() {
        var abr = ABR()
        #expect(abr.tick(Self.clean(nil)) == Int(Double(ABR.initialBitRate) * ABR.startupIncreaseFactor))
    }

    @Test func bitratePolicy() {
        #expect(BitratePolicy.controller(for: .auto, ceiling: 50_000_000)?.maximumBitRate == 50_000_000)
        #expect(BitratePolicy.controller(for: .fixed(megabitsPerSecond: 35), ceiling: 50_000_000) == nil)
        #expect(BitratePolicy.fixedRate(for: .fixed(megabitsPerSecond: 50), ceiling: 20_000_000) == 20_000_000)
        #expect(BitratePolicy.fixedRate(for: .fixed(megabitsPerSecond: 10), ceiling: 50_000_000) == 10_000_000)
        #expect(BitratePolicy.fixedRate(for: .auto, ceiling: 50_000_000) == nil)
        #expect(BitratePolicy.effectiveMaximumBitRate(for: .auto, ceiling: 50_000_000) == 50_000_000)
        #expect(
            BitratePolicy.effectiveMaximumBitRate(for: .fixed(megabitsPerSecond: 50), ceiling: 20_000_000)
                == 20_000_000)
    }
}
