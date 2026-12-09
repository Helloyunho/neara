//
//  NearaServerConfiguration.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

enum NearaServerEvent: Sendable {
    case listenerReady
    case authenticated(connectionID: UUID, peerFingerprint: Data)
    case message(StreamMessage, connectionID: UUID)
    case terminated(connectionID: UUID?, wasAuthenticated: Bool, reason: TerminationReason)

    enum TerminationReason: Sendable {
        case listenerFailed(String)
        case connectionFailed(String)
        case receiveFailed(String)
        case framingFailed(String)
        case unsupportedProtocolVersion(peer: UInt8, local: UInt8)
        case truncatedStream(String)
        case endOfStream
        case cancelled
        case authenticationTimedOut
        case sendFailed(String)
    }
}

struct NearaServerConfiguration: Sendable {
    let sendsInitialDiagnostic: Bool
    let advertisesBonjourService: Bool

    let doorbellPort: UInt16?
    let onEvent: @MainActor @Sendable (NearaServerEvent) -> Void

    init(
        sendsInitialDiagnostic: Bool, advertisesBonjourService: Bool = false,
        doorbellPort: UInt16? = nil,
        onEvent: @escaping @MainActor @Sendable (NearaServerEvent) -> Void
    ) {
        self.sendsInitialDiagnostic = sendsInitialDiagnostic
        self.advertisesBonjourService = advertisesBonjourService
        self.doorbellPort = doorbellPort
        self.onEvent = onEvent
    }
}
