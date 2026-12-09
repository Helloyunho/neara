//
//  VideoFeedback.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation

/// What the iPad tells the Mac about the video it receives, several
/// times a second: how much delay is queuing up on the way, and which
/// frames it has decoded so the encoder may use them as long-term
/// references for recovery.
nonisolated struct VideoFeedback: Equatable, Sendable {
    static let payloadSize = 13

    /// How far even the quickest frame of the last interval arrived
    /// behind the fastest recent frame, in microseconds. Zero on an
    /// idle link; rises only when a queue holds every frame back, not
    /// when one frame is late (Wi-Fi jitter, a large frame).
    let queuingDelayMicros: UInt32

    /// The first frame of the chain the iPad is decoding now: the last
    /// keyframe or recovery point it accepted.
    let chainStartSequence: UInt32

    /// The newest frame decoded from that chain. Every frame from
    /// `chainStartSequence` through this one decoded.
    let lastDecodedSequence: UInt32

    /// False while the iPad has no intact chain (waiting for a
    /// keyframe or recovery point): the sequence fields mean nothing.
    let hasDecodedChain: Bool

    static func deserialize(_ data: Data) -> Self? {
        guard data.count == payloadSize else { return nil }

        var reader = BinaryReader(data: data)

        guard let delay = reader.readBE(UInt32.self), let start = reader.readBE(UInt32.self),
            let last = reader.readBE(UInt32.self), let flags = reader.readBE(UInt8.self),
            flags <= 1, reader.remaining == 0
        else { return nil }

        return Self(
            queuingDelayMicros: delay, chainStartSequence: start, lastDecodedSequence: last,
            hasDecodedChain: flags == 1)
    }

    func serialize() -> Data {
        var result = Data()
        result.appendBE(queuingDelayMicros)
        result.appendBE(chainStartSequence)
        result.appendBE(lastDecodedSequence)
        result.appendBE(UInt8(hasDecodedChain ? 1 : 0))
        return result
    }
}

/// Estimates queuing delay from when frames were captured (Mac clock)
/// and when they arrived (iPad clock), without syncing the clocks.
///
/// The difference between the two clocks is unknown but fixed, so the
/// smallest recent difference stands for "no queue". How far a frame
/// sits above that floor is time it spent waiting in a queue.
nonisolated struct QueuingDelayEstimator: Equatable, Sendable {
    // MARK: - Private Properties

    /// Minimum one-way difference per bucket, newest last.
    private var bucketMinimums: [Int64] = []
    private var bucketStartMicros: UInt64?
    private var intervalMinimumMicros: UInt64?

    // MARK: - Properties

    /// How long one bucket of the floor's history lasts.
    static let bucketMicros: UInt64 = 1_000_000

    /// How many buckets the floor remembers. Long enough to see an idle
    /// moment, short enough to follow a route change or clock drift.
    static let bucketCount = 8

    // MARK: - Methods

    /// Records one frame. Returns its queuing delay in microseconds.
    @discardableResult mutating func add(captureMicros: UInt64, arrivalMicros: UInt64) -> UInt64 {
        let difference = Int64(bitPattern: arrivalMicros &- captureMicros)

        if let start = bucketStartMicros, arrivalMicros &- start < Self.bucketMicros,
            !bucketMinimums.isEmpty
        {
            bucketMinimums[bucketMinimums.count - 1] = min(bucketMinimums.last!, difference)
        } else {
            bucketStartMicros = arrivalMicros
            bucketMinimums.append(difference)

            if bucketMinimums.count > Self.bucketCount {
                bucketMinimums.removeFirst(bucketMinimums.count - Self.bucketCount)
            }
        }

        let floor = bucketMinimums.min() ?? difference
        let delay = UInt64(max(0, difference - floor))

        intervalMinimumMicros = min(intervalMinimumMicros ?? delay, delay)

        return delay
    }

    /// The smallest delay seen since the last call, then starts a new
    /// interval. A queue delays every frame, so it shows up here; a
    /// spike that hits only some frames does not. Zero with no frames.
    mutating func takeIntervalMinimum() -> UInt64 {
        defer { intervalMinimumMicros = nil }
        return intervalMinimumMicros ?? 0
    }

    mutating func reset() { self = Self() }
}
