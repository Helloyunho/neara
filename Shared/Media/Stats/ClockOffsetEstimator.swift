//
//  ClockOffsetEstimator.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

struct ClockOffsetEstimator: Equatable, Sendable {
    private struct Sample: Equatable, Sendable {
        let rttMicros: UInt64
        let offsetMicros: Int64
    }

    private var samples: [Sample] = []
    private var bestSample: Sample? { samples.min { lhs, rhs in lhs.rttMicros < rhs.rttMicros } }

    static let maxSamples = 10

    var offsetMicros: Int64? { bestSample?.offsetMicros }
    var bestRttMicros: UInt64? { bestSample?.rttMicros }

    mutating func add(clientSend: UInt64, clientReceive: UInt64, hostMicros: UInt64) {
        guard clientReceive >= clientSend else { return }

        let rtt = clientReceive - clientSend
        let halfRtt = rtt / 2

        let (hostAtReceive, overflow) = hostMicros.addingReportingOverflow(halfRtt)

        guard !overflow else { return }

        let offset: Int64

        if hostAtReceive >= clientReceive {
            let diff = hostAtReceive - clientReceive
            guard let signed = Int64(exactly: diff) else { return }

            offset = signed
        } else {
            let diff = clientReceive - hostAtReceive
            guard let signed = Int64(exactly: diff) else { return }

            offset = -signed
        }

        samples.append(Sample(rttMicros: rtt, offsetMicros: offset))

        if samples.count > Self.maxSamples { samples.removeFirst(samples.count - Self.maxSamples) }
    }
}
