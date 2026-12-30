//
//  SessionCapabilities.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

enum SessionAuthorizationError: Error {
    case unknownCapabilities
    case invalidCapabilityCombination
    case emptyCapabilities

    case unsupportedVersion
    case invalidState
    case connectionMismatch
    case requestMismatch
    case capabilityEscalation
    case permissionDenied
    case invalidMessage
    case timeout
    case invalidMessageDirection
    case invalidPayloadSize
    case sessionMismatch
    case replayedRequest
    case requestLimitExceeded
}

nonisolated struct SessionCapabilities: OptionSet, Codable, Sendable {
    static let videoStreaming = Self(rawValue: 1 << 0)

    static let touchInput = Self(rawValue: 1 << 1)

    static let keyboardInput = Self(rawValue: 1 << 2)

    static let audioStreaming = Self(rawValue: 1 << 3)

    /// Lets the iPad ask the Mac to unlock its lock screen after a
    /// biometric check. Granted per device by the Mac user.
    static let macUnlock = Self(rawValue: 1 << 4)

    /// Lets the iPad stream its microphone to the Mac, which exposes it as an
    /// input device. Granted per device by the Mac user.
    static let microphone = Self(rawValue: 1 << 5)

    /// Lets the iPad's game controllers drive virtual gamepads on the Mac.
    /// Granted per device by the Mac user.
    static let gamepad = Self(rawValue: 1 << 6)

    /// Keeps the iPad's and the Mac's text clipboards in step. Granted per
    /// device by the Mac user, since a clipboard often holds secrets.
    static let clipboard = Self(rawValue: 1 << 7)

    /// Lets the iPad send files into the Mac's Downloads folder. Granted per
    /// device by the Mac user.
    static let fileTransfer = Self(rawValue: 1 << 8)

    /// What a session asks for by default. Deliberately excludes
    /// `.macUnlock`, `.microphone`, `.clipboard` and `.fileTransfer`, which must
    /// be requested and granted on their own.
    static let all: Self = [
        .videoStreaming, .touchInput, .keyboardInput, .audioStreaming, .gamepad,
    ]

    /// Every capability this version understands, used to reject unknown bits.
    static let known: Self = all.union([.macUnlock, .microphone, .clipboard, .fileTransfer])

    let rawValue: UInt16
}

nonisolated extension SessionCapabilities {
    func validate(allowEmpty: Bool = false) throws {
        guard rawValue & ~Self.known.rawValue == 0 else {
            throw SessionAuthorizationError.unknownCapabilities
        }

        if isEmpty {
            guard allowEmpty else { throw SessionAuthorizationError.emptyCapabilities }
            return
        }

        guard contains(.videoStreaming) else {
            throw SessionAuthorizationError.invalidCapabilityCombination
        }
    }
}

enum PermissionDecision: Equatable, Sendable {
    case apply(SessionCapabilities)
    case needsApproval(requested: SessionCapabilities, extra: SessionCapabilities)
}

enum PermissionCeiling {
    static func decide(requested: SessionCapabilities, savedGrant: SessionCapabilities) throws
        -> PermissionDecision
    {
        try requested.validate()
        if requested.isSubset(of: savedGrant) { return .apply(requested) }
        let extra = requested.subtracting(savedGrant)
        return .needsApproval(requested: requested, extra: extra)
    }

    static func approve(requested: SessionCapabilities, savedGrant: SessionCapabilities)
        -> SessionCapabilities
    { savedGrant.union(requested) }
}
