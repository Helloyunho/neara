//
//  VideoFrameReorderBufferTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct VideoFrameReorderBufferTest {
    enum TestError: Error {
        case failed(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        func check(
            _ condition: Bool,
            _ description: String
        ) throws {
            guard condition else {
                throw TestError.failed(description)
            }

            print("[VideoReorder] PASS:", description)
        }

        func unit(
            _ seq: UInt32,
            keyframe: Bool = false,
            configured: Bool = false
        ) -> VideoFrameUnit {
            VideoFrameUnit(
                configuration: configured
                    ? StreamMessage(
                        type: .videoConfiguration,
                        flags: [],
                        sequenceNumber: 0,
                        timestamp: 0,
                        payload: Data([9])
                    )
                    : nil,
                frame: StreamMessage(
                    type: .videoFrame,
                    flags: keyframe ? [.keyframe] : [],
                    sequenceNumber: seq,
                    timestamp: UInt64(seq),
                    payload: Data([1])
                )
            )
        }

        func seqs(_ output: VideoReorderOutput) -> [UInt32] {
            output.deliver.map(\.frame.sequenceNumber)
        }

        let t0 = ContinuousClock.now

        // in-order frames pass straight through
        do {
            var buffer = VideoFrameReorderBuffer()
            let a = buffer.insert(unit(1, keyframe: true), now: t0)
            let b = buffer.insert(unit(2), now: t0)
            let c = buffer.insert(unit(3), now: t0)
            try check(
                seqs(a) == [1] && seqs(b) == [2] && seqs(c) == [3],
                "in-order frames pass straight through"
            )
        }

        // out-of-order frames are reordered
        do {
            var buffer = VideoFrameReorderBuffer()
            _ = buffer.insert(unit(1, keyframe: true), now: t0)
            let early = buffer.insert(unit(3), now: t0)
            let fill = buffer.insert(unit(2), now: t0)
            try check(
                seqs(early).isEmpty && seqs(fill) == [2, 3],
                "out-of-order frames are reordered"
            )
        }

        // non-keyframes before the first keyframe are dropped
        do {
            var buffer = VideoFrameReorderBuffer()
            let a = buffer.insert(unit(5), now: t0)
            let b = buffer.insert(unit(6), now: t0)
            let c = buffer.insert(unit(7, keyframe: true), now: t0)
            try check(
                seqs(a).isEmpty && seqs(b).isEmpty && seqs(c) == [7],
                "non-keyframes before the first keyframe are dropped"
            )
        }

        // keyframe resets order
        do {
            var buffer = VideoFrameReorderBuffer()
            _ = buffer.insert(unit(1, keyframe: true), now: t0)
            _ = buffer.insert(unit(3), now: t0)
            let key = buffer.insert(unit(10, keyframe: true), now: t0)
            let stale = buffer.insert(unit(2), now: t0)
            try check(
                seqs(key) == [10] && seqs(stale).isEmpty,
                "keyframe resets order"
            )
        }

        // a keyframe also releases buffered frames that follow it
        do {
            var buffer = VideoFrameReorderBuffer()
            _ = buffer.insert(unit(1, keyframe: true), now: t0)
            _ = buffer.insert(unit(12), now: t0)
            let key = buffer.insert(unit(11, keyframe: true), now: t0)
            try check(
                seqs(key) == [11, 12],
                "a keyframe releases the buffered frames after it"
            )
        }

        // gap past deadline gives up
        do {
            var buffer = VideoFrameReorderBuffer()
            _ = buffer.insert(unit(1, keyframe: true), now: t0)
            _ = buffer.insert(unit(3), now: t0)
            let before = buffer.expire(now: t0 + .milliseconds(49))
            let after = buffer.expire(now: t0 + .milliseconds(51))
            let next = buffer.insert(unit(4), now: t0 + .milliseconds(52))
            let key = buffer.insert(
                unit(5, keyframe: true),
                now: t0 + .milliseconds(53)
            )
            try check(
                !before.gaveUp && after.gaveUp && after.deliver.isEmpty && seqs(next).isEmpty
                    && seqs(key) == [5],
                "gap past deadline gives up"
            )
        }

        // giving up signals once until a keyframe
        do {
            var buffer = VideoFrameReorderBuffer()
            _ = buffer.insert(unit(1, keyframe: true), now: t0)
            _ = buffer.insert(unit(3), now: t0)
            let first = buffer.expire(now: t0 + .milliseconds(60))
            var again = false
            for seq: UInt32 in 4...8 {
                again =
                    again
                    || buffer.insert(
                        unit(seq),
                        now: t0 + .milliseconds(61)
                    ).gaveUp
            }
            again = again || buffer.expire(now: t0 + .seconds(5)).gaveUp
            try check(
                first.gaveUp && !again,
                "giving up signals once until a keyframe"
            )

            _ = buffer.insert(unit(20, keyframe: true), now: t0 + .seconds(6))
            _ = buffer.insert(unit(22), now: t0 + .seconds(6))
            let second = buffer.expire(
                now: t0 + .seconds(6) + .milliseconds(60)
            )
            try check(
                second.gaveUp,
                "after a keyframe, a new gap can give up again"
            )
        }

        // a recovery point resumes after giving up, without a keyframe
        do {
            var buffer = VideoFrameReorderBuffer()
            _ = buffer.insert(unit(1, keyframe: true), now: t0)
            _ = buffer.insert(unit(3), now: t0)
            let gaveUp = buffer.expire(now: t0 + .milliseconds(60))
            let plain = buffer.insert(unit(4), now: t0 + .milliseconds(61))
            let recovery = VideoFrameUnit(
                configuration: nil,
                frame: StreamMessage(
                    type: .videoFrame, flags: [.recoveryPoint], sequenceNumber: 5,
                    timestamp: 5, payload: Data([1])))
            let resumed = buffer.insert(recovery, now: t0 + .milliseconds(62))
            let after = buffer.insert(unit(6), now: t0 + .milliseconds(63))
            try check(
                gaveUp.gaveUp && seqs(plain).isEmpty && seqs(resumed) == [5]
                    && seqs(after) == [6],
                "a recovery point resumes after giving up, without a keyframe"
            )
        }

        // over capacity gives up
        do {
            var buffer = VideoFrameReorderBuffer(capacity: 4)
            _ = buffer.insert(unit(1, keyframe: true), now: t0)
            var results: [Bool] = []
            for seq: UInt32 in 3...7 {
                results.append(buffer.insert(unit(seq), now: t0).gaveUp)
            }
            try check(
                results == [false, false, false, false, true],
                "over capacity gives up"
            )
        }

        // wrap-around keeps order
        do {
            var buffer = VideoFrameReorderBuffer()
            let key = buffer.insert(
                unit(UInt32.max - 1, keyframe: true),
                now: t0
            )
            let early = buffer.insert(unit(0), now: t0)
            let fill = buffer.insert(unit(UInt32.max), now: t0)
            try check(
                seqs(key) == [UInt32.max - 1] && seqs(early).isEmpty
                    && seqs(fill) == [UInt32.max, 0],
                "wrap-around keeps order"
            )
        }

        // nextDeadline
        do {
            var buffer = VideoFrameReorderBuffer()
            _ = buffer.insert(unit(1, keyframe: true), now: t0)
            let idle = buffer.nextDeadline
            _ = buffer.insert(unit(3), now: t0 + .milliseconds(5))
            _ = buffer.insert(unit(4), now: t0 + .milliseconds(9))
            try check(
                idle == nil && buffer.nextDeadline == t0 + .milliseconds(55),
                "nextDeadline is the first waiting frame plus 50 ms"
            )
            _ = buffer.insert(unit(2), now: t0 + .milliseconds(10))
            try check(
                buffer.nextDeadline == nil,
                "nextDeadline clears once the gap fills"
            )
        }

        // configuration travels with its keyframe
        do {
            var buffer = VideoFrameReorderBuffer()
            let out = buffer.insert(
                unit(1, keyframe: true, configured: true),
                now: t0
            )
            try check(
                out.deliver.first?.configuration?.type == .videoConfiguration,
                "configuration travels with its keyframe"
            )
        }

        // a new session restarts sequence numbers; its keyframe still plays
        do {
            var buffer = VideoFrameReorderBuffer()
            _ = buffer.insert(unit(500, keyframe: true), now: t0)
            _ = buffer.insert(unit(501), now: t0)
            let key = buffer.insert(unit(1, keyframe: true), now: t0)
            let next = buffer.insert(unit(2), now: t0)
            try check(
                seqs(key) == [1] && seqs(next) == [2],
                "keyframe with lower sequence after sender restart is accepted"
            )
        }

        // reset forgets everything
        do {
            var buffer = VideoFrameReorderBuffer()
            _ = buffer.insert(unit(1, keyframe: true), now: t0)
            buffer.reset()
            let out = buffer.insert(unit(2), now: t0)
            try check(
                seqs(out).isEmpty && buffer.nextDeadline == nil,
                "reset waits for a keyframe again"
            )
        }
    }
}
