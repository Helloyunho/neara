//
//  PairingLifecyclePolicy.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

enum PairingLifecyclePolicy {
    static func isBeforeDeadline(now: ContinuousClock.Instant, deadline: ContinuousClock.Instant?)
        -> Bool
    {
        guard let deadline else { return false }

        return now < deadline
    }

    static func ownsOperation(expectedID: UUID, activeID: UUID?) -> Bool { activeID == expectedID }

    static func ownsConnection(
        expectedOperationID: UUID, activeOperationID: UUID?,
        expectedConnectionID: UUID, activeConnectionID: UUID?
    ) -> Bool {
        ownsOperation(expectedID: expectedOperationID, activeID: activeOperationID)
            && activeConnectionID == expectedConnectionID
    }

    static func shouldExpire(
        now: ContinuousClock.Instant,
        scheduledDeadline: ContinuousClock.Instant, activeDeadline: ContinuousClock.Instant?,
        expectedOperationID: UUID, activeOperationID: UUID?,
        phaseMatches: Bool
    ) -> Bool {
        guard ownsOperation(expectedID: expectedOperationID, activeID: activeOperationID),
            activeDeadline == scheduledDeadline, phaseMatches,
            now >= scheduledDeadline
        else { return false }

        return true
    }

    static func attemptLimitReached(failedAttempts: Int, maximum: Int) -> Bool {
        !(failedAttempts >= 0 && maximum > 0) || failedAttempts >= maximum
    }

    static func shouldAbortProvisional(
        bootstrapRequestID: UUID?, provisionalRequestID: UUID?, responseWasSubmitted: Bool
    ) -> Bool {
        guard !responseWasSubmitted, let bootstrapRequestID, let provisionalRequestID else {
            return false
        }

        return bootstrapRequestID == provisionalRequestID
    }
}
