//
//  ConcurrentSessionPolicy.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation

struct ActiveSessionSummary: Equatable, Sendable {
    let connectionID: UUID
    let fingerprint: Data
    let deviceName: String
}

enum ConcurrentSessionDecision: Equatable, Sendable {
    case accept
    case busy(deviceName: String?)
}

enum ConcurrentSessionPolicy {
    static let maximumSessions = 4

    static func decide(
        requesterFingerprint: Data, allowConcurrent: Bool, active: [ActiveSessionSummary]
    ) -> ConcurrentSessionDecision {
        let others = active.filter { $0.fingerprint != requesterFingerprint }
        guard let firstOther = others.first else { return .accept }
        if !allowConcurrent { return .busy(deviceName: firstOther.deviceName) }
        if others.count < maximumSessions { return .accept }

        return .busy(deviceName: nil)
    }
}
