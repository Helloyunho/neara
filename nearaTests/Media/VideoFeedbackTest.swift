//
//  VideoFeedbackTest.swift
//  neara
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct VideoFeedbackTest {
    @Test func roundTrip() throws {
        let feedback = VideoFeedback(
            queuingDelayMicros: 12_345, chainStartSequence: 7, lastDecodedSequence: UInt32.max,
            hasDecodedChain: true)
        let data = feedback.serialize()

        #expect(data.count == VideoFeedback.payloadSize)
        #expect(VideoFeedback.deserialize(data) == feedback)
    }

    @Test func rejectsMalformed() {
        let good = VideoFeedback(
            queuingDelayMicros: 0, chainStartSequence: 0, lastDecodedSequence: 0,
            hasDecodedChain: false
        ).serialize()

        #expect(VideoFeedback.deserialize(good.dropLast()) == nil)
        #expect(VideoFeedback.deserialize(good + Data([0])) == nil)

        var badFlags = good
        badFlags[badFlags.count - 1] = 2
        #expect(VideoFeedback.deserialize(badFlags) == nil)
    }

    @Test func policyAcceptsOnlyClientFeedback() throws {
        let policy = try #require(SessionMessagePolicy.policy(for: .videoFeedback))

        #expect(policy.senderRole == .client)
        #expect(policy.minimumPayloadSize == VideoFeedback.payloadSize)
        #expect(policy.maximumPayloadSize == VideoFeedback.payloadSize)
        #expect(MessageLane(.videoFeedback) == .control)
    }

    @Test func recoveryPointFlagIsValidOnlyOnFrames() {
        #expect(MessageFlags.recoveryPoint.isValid(for: .videoFrame))
        #expect(!MessageFlags.recoveryPoint.isValid(for: .videoConfiguration))
    }

    @Test func delayIgnoresClockOffset() {
        var estimator = QueuingDelayEstimator()
        // The iPad's clock is 5 s ahead and frames take 3 ms on an idle link.
        let offset: UInt64 = 5_000_000

        for frame in 0..<10 {
            let capture = UInt64(frame) * 16_000
            let delay = estimator.add(captureMicros: capture, arrivalMicros: capture + offset + 3_000)
            #expect(delay == 0)
        }

        #expect(estimator.takeIntervalMinimum() == 0)
    }

    @Test func delayMeasuresQueueGrowth() {
        var estimator = QueuingDelayEstimator()

        for frame in 0..<5 {
            let capture = UInt64(frame) * 16_000
            estimator.add(captureMicros: capture, arrivalMicros: capture + 2_000)
        }
        _ = estimator.takeIntervalMinimum()

        // A queue builds: each frame waits 10 ms more than the last.
        var last: UInt64 = 0
        for step in 1...4 {
            let capture = UInt64(4 + step) * 16_000
            last = estimator.add(
                captureMicros: capture, arrivalMicros: capture + 2_000 + UInt64(step) * 10_000)
        }

        #expect(last == 40_000)
        // Every frame in the interval was held back at least 10 ms.
        #expect(estimator.takeIntervalMinimum() == 10_000)
        #expect(estimator.takeIntervalMinimum() == 0)
    }

    @Test func delayIgnoresSpikes() {
        var estimator = QueuingDelayEstimator()

        // Wi-Fi jitter: one frame in five arrives 150 ms late.
        for frame in 0..<20 {
            let capture = UInt64(frame) * 16_000
            let late: UInt64 = frame % 5 == 4 ? 150_000 : 0
            estimator.add(captureMicros: capture, arrivalMicros: capture + 2_000 + late)
        }

        #expect(estimator.takeIntervalMinimum() == 0)
    }

    @Test func delayFloorForgetsOldBuckets() {
        var estimator = QueuingDelayEstimator()

        // An unusually fast frame long ago...
        estimator.add(captureMicros: 0, arrivalMicros: 1_000)

        // ...is forgotten once newer buckets roll past it.
        var delay: UInt64 = 0
        for second in 1...(QueuingDelayEstimator.bucketCount + 1) {
            let capture = UInt64(second) * QueuingDelayEstimator.bucketMicros
            delay = estimator.add(captureMicros: capture, arrivalMicros: capture + 20_000)
        }

        #expect(delay == 0)
    }
}
