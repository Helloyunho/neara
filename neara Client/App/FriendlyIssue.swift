//
//  FriendlyIssue.swift
//  neara
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation

nonisolated enum FriendlyIssue: Equatable, Sendable {
    case busy(deviceName: String?)
    case denied
    case unreachable(macName: String)
    case versionMismatch(peer: UInt8, local: UInt8)
    case pairingCodeUnavailable(reason: String)
    case identityFailed
    case screenRecordingMissing
    case permissionDeniedMidSession
    case connectionLost(macName: String)
    case other(raw: String)
}

nonisolated struct FriendlyStatus: Equatable, Sendable {
    // MARK: - Properties

    let title: String
    let message: String
    let rawDetail: String?

    // MARK: - Methods

    static func make(_ issue: FriendlyIssue, raw: String? = nil) -> FriendlyStatus {
        switch issue {
        case .busy(let deviceName):
            let title: String
            if let deviceName, !deviceName.isEmpty {
                title = String(
                    localized: "In use by \(deviceName)",
                    comment:
                        "Status title when another device is using the Mac. The argument is that device's name."
                )
            } else {
                title = String(localized: "This Mac is busy")
            }
            return FriendlyStatus(
                title: title,
                message: String(
                    localized:
                        "Someone else is using this Mac right now. Try again when they're done."),
                rawDetail: raw)

        case .denied:
            return FriendlyStatus(
                title: String(
                    localized: "Your Mac said no",
                    comment: "Status title when the Mac declined the request."),
                message: String(
                    localized: "Ask whoever is at the Mac to allow it, then try again."),
                rawDetail: raw)

        case .unreachable(let macName):
            return FriendlyStatus(
                title: String(
                    localized: "Can't reach \(macName)",
                    comment: "Status title. The argument is the Mac's name."),
                message:
                    String(
                        localized:
                            "Make sure neara is open on your Mac and both devices are on the same network."
                    ),
                rawDetail: raw)

        case .versionMismatch(let peer, let local):
            return FriendlyStatus(
                title: String(localized: "Update needed"),
                message:
                    String(
                        localized:
                            "This Mac runs a different version of neara (protocol v\(Int(peer)), this device v\(Int(local))). Update both apps.",
                        comment:
                            "Protocol version mismatch. The arguments are the protocol versions of the Mac and this device."
                    ),
                rawDetail: raw)

        case .pairingCodeUnavailable(let reason):
            return FriendlyStatus(
                title: String(localized: "Your Mac can't show a code right now"), message: reason,
                rawDetail: raw)

        case .identityFailed:
            return FriendlyStatus(
                title: String(localized: "neara couldn't set up its secure identity"),
                message: String(localized: "Try again. If it keeps happening, restart the app."),
                rawDetail: raw)

        case .screenRecordingMissing:
            return FriendlyStatus(
                title: String(localized: "Your Mac needs Screen Recording permission"),
                message: String(
                    localized:
                        "On your Mac, open neara's welcome window and turn on Screen Recording."),
                rawDetail: raw)

        case .permissionDeniedMidSession:
            return FriendlyStatus(
                title: String(localized: "Permission not changed"),
                message: String(localized: "Your Mac kept the current permissions."),
                rawDetail: raw)

        case .connectionLost(let macName):
            return FriendlyStatus(
                title: String(
                    localized: "Lost connection to \(macName)",
                    comment: "Status title. The argument is the Mac's name."),
                message: String(localized: "Check the network, then tap to reconnect."),
                rawDetail: raw)

        case .other(let issueRaw):
            return FriendlyStatus(
                title: String(localized: "Something went wrong"),
                message: String(localized: "Turn on connection details in Settings to see more."),
                rawDetail: raw ?? issueRaw)
        }
    }
}
