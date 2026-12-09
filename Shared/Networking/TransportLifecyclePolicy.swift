//
//  TransportLifecyclePolicy.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

enum TransportLifecyclePolicy {
    static func permitsAuthentication(
        now: ContinuousClock.Instant, deadline: ContinuousClock.Instant?
    ) -> Bool {
        guard let deadline else { return false }

        return now < deadline
    }

    static func shouldExpireAuthentication(
        now: ContinuousClock.Instant, scheduledDeadline: ContinuousClock.Instant,
        activeDeadline: ContinuousClock.Instant?,
        scheduledConnectionID: UUID, activeConnectionID: UUID?,
        authenticatedConnectionID: UUID?,
        generation: UUID, fence: SessionFence
    ) -> Bool {
        fence.isCurrentTransport(generation) && activeConnectionID == scheduledConnectionID
            && authenticatedConnectionID == nil && activeDeadline == scheduledDeadline
            && now >= scheduledDeadline
    }

    static func permitsEventDelivery(isTerminal: Bool, generation: UUID, fence: SessionFence)
        -> Bool
    { isTerminal || fence.isCurrentTransport(generation) }

    static func ownsConnectionFailure(
        generation: UUID, activeGeneration: UUID?,

        failedConnectionID: UUID, activeConnectionID: UUID?,

        fence: SessionFence
    ) -> Bool {
        activeGeneration == generation && activeConnectionID == failedConnectionID
            && fence.isCurrentTransport(generation)
    }

    static func permitsTermination(generation: UUID, activeGeneration: UUID?, fence: SessionFence)
        -> Bool
    { activeGeneration == generation && fence.isCurrentTransport(generation) }
}
