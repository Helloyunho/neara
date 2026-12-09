//
//  SessionTouchAdmission.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation

@MainActor final class SessionTouchAdmission {

    let scope: SessionWorkScope
    let deviceGeneration: UUID

    private(set) var isClosed = false
    var context: SessionContext { scope.context }

    init(scope: SessionWorkScope, deviceGeneration: UUID) {
        self.scope = scope
        self.deviceGeneration = deviceGeneration
    }

    func permitsInput(context: SessionContext, deviceGeneration: UUID) -> Bool {
        !isClosed && scope.isActive && self.context == context
            && self.deviceGeneration == deviceGeneration
    }

    func close() { isClosed = true }
}
