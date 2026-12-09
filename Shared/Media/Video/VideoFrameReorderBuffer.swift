//
//  VideoFrameReorderBuffer.swift
//  neara
//
//  Created by Helloyunho on 12/5/26.
//

import Foundation

/// What one video stream carries: the frame, preceded by its decoder
/// configuration when the frame is a keyframe that changes it.
struct VideoFrameUnit: Equatable, Sendable {
    let configuration: StreamMessage?
    let frame: StreamMessage
}

struct VideoReorderOutput: Equatable {
    /// Frames ready for the decoder, in decode order.
    var deliver: [VideoFrameUnit] = []
    /// True exactly when a missing frame was just abandoned. The caller
    /// reports a dropped frame so the receiver asks for a keyframe.
    var gaveUp = false
}

/// Puts video frames back in order before decoding.
///
/// Each frame arrives on its own QUIC stream, so frames can complete
/// out of order. Frames are released in sequence order; when one is
/// missing for longer than `deadline`, the buffer gives up on it and
/// waits for the next keyframe instead of stalling the picture.
struct VideoFrameReorderBuffer {
    // MARK: - Private Properties

    private var awaitingKeyframe = true
    private var next: UInt32 = 0
    private var pending: [UInt32: VideoFrameUnit] = [:]
    private var waitingSince: ContinuousClock.Instant?

    // MARK: - Private Methods

    /// Serial-number order that survives wrapping past `UInt32.max`.
    private static func isBefore(_ a: UInt32, _ b: UInt32) -> Bool { Int32(bitPattern: b &- a) > 0 }

    private mutating func drain(into output: inout VideoReorderOutput, now: ContinuousClock.Instant)
    {
        while let unit = pending.removeValue(forKey: next) {
            output.deliver.append(unit)
            next &+= 1
        }

        // Anything still pending sits behind a new gap that opens now.
        waitingSince = pending.isEmpty ? nil : now
    }

    private mutating func giveUp(_ output: inout VideoReorderOutput) {
        pending.removeAll()
        waitingSince = nil
        awaitingKeyframe = true
        output.gaveUp = true
    }

    // MARK: - Properties

    let deadline: Duration
    let capacity: Int

    /// When `expire` should next be called; nil when nothing is waiting.
    var nextDeadline: ContinuousClock.Instant? { waitingSince.map { $0 + deadline } }

    // MARK: - Initialization

    init(deadline: Duration = .milliseconds(50), capacity: Int = 32) {
        self.deadline = deadline
        self.capacity = capacity
    }

    // MARK: - Methods

    mutating func reset() {
        awaitingKeyframe = true
        next = 0
        pending.removeAll()
        waitingSince = nil
    }

    mutating func insert(_ unit: VideoFrameUnit, now: ContinuousClock.Instant) -> VideoReorderOutput
    {
        let seq = unit.frame.sequenceNumber
        var output = VideoReorderOutput()

        if unit.frame.flags.contains(.keyframe) || unit.frame.flags.contains(.recoveryPoint) {
            // A keyframe always restarts the order, even with a lower
            // sequence number: a new session's sender counts from zero.
            // A recovery point restarts it too: it decodes without the
            // frames before it, which belong to a broken chain.
            awaitingKeyframe = false
            pending = pending.filter { Self.isBefore(seq, $0.key) }
            output.deliver.append(unit)
            next = seq &+ 1
            drain(into: &output, now: now)
            return output
        }

        guard !awaitingKeyframe else { return output }

        if seq == next {
            output.deliver.append(unit)
            next = seq &+ 1
            drain(into: &output, now: now)
        } else if Self.isBefore(next, seq) {
            pending[seq] = unit
            if waitingSince == nil { waitingSince = now }
            if pending.count > capacity { giveUp(&output) }
        }

        return output
    }

    mutating func expire(now: ContinuousClock.Instant) -> VideoReorderOutput {
        var output = VideoReorderOutput()
        if let deadline = nextDeadline, now >= deadline { giveUp(&output) }
        return output
    }
}
