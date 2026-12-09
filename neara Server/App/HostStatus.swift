//
//  HostStatus.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation

enum HostStatus: Equatable {
    // MARK: - Cases

    case starting
    case failed(String)
    case waiting
    case pairing
    case connected(deviceName: String)

    case inSession(deviceName: String, capabilities: SessionCapabilities, count: Int = 1)

    // MARK: - Properties

    var symbolName: String {
        switch self {
        case .starting, .waiting, .connected: return "display"
        case .pairing: return "qrcode"
        case .inSession: return "display.and.arrow.down"
        case .failed: return "exclamationmark.triangle"
        }
    }

    var title: String {
        switch self {
        case .starting: return String(localized: "Starting...")
        case .failed(let message):
            return String(
                localized: "Couldn't start: \(message)",
                comment: "The argument is a technical error description.")
        case .waiting: return String(localized: "Waiting for your device")
        case .pairing: return String(localized: "Pairing...")
        case .connected(let deviceName):
            return String(
                localized: "\(deviceName) connected", comment: "The argument is the device's name.")
        case .inSession(let deviceName, _, let count):
            if count > 1 {
                return String(
                    localized: "\(count) devices are using this Mac",
                    comment: "The argument is the number of devices in a session.")
            }
            return String(
                localized: "\(deviceName) is using this Mac",
                comment: "The argument is the device's name.")
        }
    }
}

struct HostMenuBarBadge: Equatable {
    let pendingApprovals: Int

    var isVisible: Bool { pendingApprovals > 0 }
}

extension HostController {
    var isPairingActive: Bool {
        bootstrapOperationID != nil || pendingPairingRequest != nil || provisionalRequestID != nil
            || isPreparingConnection
    }

    var status: HostStatus {
        switch identityState {
        case .idle, .initializing: return .starting
        case .failed(let message): return .failed(message)
        case .ready: break
        }

        if let trustRemovalError { return .failed(trustRemovalError) }

        let livePeers = activeSessionPeers
        if let primary = livePeers.first, let grant = primary.activeGrant {
            let name = primary.session?.peer.card.deviceName ?? primary.device.card.deviceName
            let capabilities: SessionCapabilities
            if livePeers.count == 1 {
                capabilities = grant.grantedCapabilities
            } else {
                capabilities = livePeers.reduce(into: SessionCapabilities()) { result, peer in
                    if let peerGrant = peer.activeGrant {
                        result.formUnion(peerGrant.grantedCapabilities)
                    }
                }
            }

            return .inSession(deviceName: name, capabilities: capabilities, count: livePeers.count)
        }

        if isPairingActive { return .pairing }

        if let connectedPeer = mostRecentVerifiedPeer {
            return .connected(deviceName: connectedPeer.device.card.deviceName)
        }

        switch trustedConnectionState {
        case .connected: return .connected(deviceName: activePeerDeviceName ?? "device")
        case .failed(let message): return .failed(message)
        case .listening, .authenticating, .verifyingTrust: return .waiting
        case .disconnected, .connecting: return .starting
        }
    }

    var menuBarBadge: HostMenuBarBadge {
        HostMenuBarBadge(pendingApprovals: approvalLedger.pending.count)
    }

    var appliedModeSummary: String? { mostRecentActiveSessionPeer?.appliedModeSummary }
}
