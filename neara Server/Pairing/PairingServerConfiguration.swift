//
//  PairingServerConfiguration.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

enum PairingServerStopReason {
    case invitationExpired
    case attemptLimitReached
    case listenerFailed(String)

    case peerDisconnected
    case approvalTimedOut
    case responseTimedOut

    case unexpectedData
    case receiveFailed(String)
    case responseFailed(String)

    case responseSubmitted(PairingDecision)
    case cancelled
}

enum PairingServerEvent {
    case pendingRequest(PendingPairingRequest)

    case stopped(requestID: UUID?, reason: PairingServerStopReason)
}

struct PairingServerConfiguration {
    let operationID: UUID
    let invitationID: UUID

    let onEvent: @MainActor (PairingServerEvent) -> Void
}
