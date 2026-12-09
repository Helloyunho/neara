//
//  NearaConnectionConfiguration.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

enum NearaConnectionEvent: Sendable {

    case authenticated(connectionID: UUID)
    case message(StreamMessage, connectionID: UUID)

    /// Video frames were dropped because the main thread fell
    /// behind (receive budget full). Delivered in order with the
    /// surviving messages so the receiver can wait for a keyframe.
    case videoDropped(connectionID: UUID)

    case terminated(connectionID: UUID, wasAuthenticated: Bool, reason: TerminationReason)

    enum TerminationReason: Sendable {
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

struct NearaConnectionConfiguration: Sendable {
    let onEvent: @MainActor @Sendable (NearaConnectionEvent) -> Void
}
