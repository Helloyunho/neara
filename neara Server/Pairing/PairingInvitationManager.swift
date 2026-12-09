//
//  PairingInvitationManager.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

@MainActor final class PairingInvitationManager {
    // MARK: - Private Properties

    private let now: () -> ContinuousClock.Instant

    private var deadline: ContinuousClock.Instant?

    // MARK: - Properties

    private(set) var activeInvitation: PairingInvitation?

    var remainingLifetime: Duration? {
        guard let deadline else { return nil }

        return max(.zero, now().duration(to: deadline))
    }

    // MARK: - Initialization

    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now }) {
        self.now = now
    }

    // MARK: - Methods

    func create(hostCard: PairingCard) throws -> PairingInvitation {
        // Invalidate any previous invitation.
        invalidate()

        let invitation = PairingInvitation(
            version: 1, invitationID: UUID(), hostCard: hostCard, pairingPort: 42322,
            secret: try PairingSecret.generate(), expiresAt: Date().addingTimeInterval(120))

        try invitation.validate()

        deadline = now().advanced(by: .seconds(120))

        activeInvitation = invitation

        return invitation
    }

    func invalidate() {
        activeInvitation = nil
        deadline = nil
    }

    func invalidate(invitationID: UUID) {
        guard activeInvitation?.invitationID == invitationID else { return }

        invalidate()
    }

    func isActive(invitationID: UUID) -> Bool {
        guard activeInvitation?.invitationID == invitationID else { return false }

        return PairingLifecyclePolicy.isBeforeDeadline(now: now(), deadline: deadline)
    }

    func consume(invitationID: UUID, secret: Data) -> Bool {
        guard let invitation = activeInvitation, let deadline else { return false }

        guard PairingLifecyclePolicy.isBeforeDeadline(now: now(), deadline: deadline) else {
            invalidate()
            return false
        }

        guard invitation.invitationID == invitationID,
            PairingSecret.matches(expected: invitation.secret, received: secret)
        else { return false }

        invalidate()

        return true
    }
}
