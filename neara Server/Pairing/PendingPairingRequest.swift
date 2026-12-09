//
//  PendingPairingRequest.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

struct PendingPairingRequest: Equatable {

    let invitationID: UUID
    let requestID: UUID
    let clientCard: PairingCard

    init(request: PairingRequest) {
        invitationID = request.invitationID
        requestID = request.requestID
        clientCard = request.clientCard
    }
}
