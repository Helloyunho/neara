//
//  HostPeer.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Observation

/// Pure mapping between authenticated connection IDs and trusted client
/// certificate fingerprints. Enforces at most one connection per fingerprint.
struct HostPeerRouter: Equatable, Sendable {
    // MARK: - Private Properties

    private var fingerprintByConnection: [UUID: Data] = [:]
    private var connectionByFingerprint: [Data: UUID] = [:]

    // MARK: - Properties

    var isEmpty: Bool { fingerprintByConnection.isEmpty }
    var count: Int { fingerprintByConnection.count }

    // MARK: - Methods

    /// Registers `connectionID` for `fingerprint`.
    /// If another connection is already registered for `fingerprint`,
    /// replaces it and returns the replaced connection ID.
    @discardableResult mutating func add(connectionID: UUID, fingerprint: Data) -> UUID? {
        if let previousFingerprint = fingerprintByConnection[connectionID],
            previousFingerprint != fingerprint
        {
            connectionByFingerprint.removeValue(forKey: previousFingerprint)
        }

        let replaced = connectionByFingerprint[fingerprint]
        if let replaced, replaced != connectionID {
            fingerprintByConnection.removeValue(forKey: replaced)
        }

        fingerprintByConnection[connectionID] = fingerprint
        connectionByFingerprint[fingerprint] = connectionID

        return replaced == connectionID ? nil : replaced
    }

    @discardableResult mutating func remove(connectionID: UUID) -> Data? {
        guard let fingerprint = fingerprintByConnection.removeValue(forKey: connectionID) else {
            return nil
        }

        if connectionByFingerprint[fingerprint] == connectionID {
            connectionByFingerprint.removeValue(forKey: fingerprint)
        }

        return fingerprint
    }

    mutating func removeAll() {
        fingerprintByConnection.removeAll()
        connectionByFingerprint.removeAll()
    }

    func contains(connectionID: UUID) -> Bool { fingerprintByConnection[connectionID] != nil }

    func fingerprint(for connectionID: UUID) -> Data? { fingerprintByConnection[connectionID] }

    func connectionID(for fingerprint: Data) -> UUID? { connectionByFingerprint[fingerprint] }
}

/// Per-iPad authenticated connection and session state owned by `HostController`.
@MainActor @Observable final class HostPeer: Identifiable {
    // MARK: - Types

    struct PendingPermissionChange: Equatable {
        let connectionID: UUID
        let sessionID: UUID
        let request: PermissionChangeRequest
        let baseCapabilities: SessionCapabilities
        let extraCapabilities: SessionCapabilities
    }

    // MARK: - Properties

    let connectionID: UUID
    let fingerprint: Data
    let connectedSequence: UInt64

    @ObservationIgnored let reconnectTimer = DeadlineTimer()
    @ObservationIgnored let sessionResources = SessionResources()
    @ObservationIgnored let fileReceiver = HostFileReceiver()
    @ObservationIgnored let sessionApprovalTimer = DeadlineTimer()
    @ObservationIgnored let permissionChangeApprovalTimer = DeadlineTimer()
    @ObservationIgnored let sessionTerminationTimer = DeadlineTimer()
    @ObservationIgnored let grantHandshakeTimer = DeadlineTimer()

    var id: UUID { connectionID }
    var sessionStartedSequence: UInt64 = 0
    var device: TrustedDevice

    var buildInfo: NearaBuildInfo?
    var isVerified = false

    @ObservationIgnored var expectedReconnectHandshake: ReconnectHandshake?

    var sessionAuthorizer = SessionAuthorizer()
    var session: HostSession?
    var fileSender: HostFileSender?

    var pendingSessionBaseCapabilities: SessionCapabilities?
    var pendingSessionExtraCapabilities: SessionCapabilities?
    var pendingPermissionChange: PendingPermissionChange?

    @ObservationIgnored var seenPermissionChangeRequestIDs: Set<UUID> = []
    @ObservationIgnored var pendingDisplayConfigurationRequest: DisplayConfigurationRequest?
    @ObservationIgnored var displayConfigurationTask: Task<Void, Never>?
    @ObservationIgnored var displayConfigurationTaskID: UUID?

    var activeGrant: SessionGrant? {
        guard case .authorized(let authorizedConnectionID, let grant) = sessionAuthorizer.state,
            authorizedConnectionID == connectionID
        else { return nil }

        return grant
    }
    var isInSession: Bool { activeGrant != nil }
    var isAwaitingGrantAcknowledgment: Bool {
        guard
            case .awaitingGrantAcknowledgment(let pendingConnectionID, _) = sessionAuthorizer.state,
            pendingConnectionID == connectionID
        else { return false }

        return true
    }
    var appliedModeSummary: String? {
        guard let session, let mode = session.currentDisplayMode else { return nil }

        let bps = session.currentMaximumBitRate
        let bitrateText: String
        if bps % 1_000_000 == 0 {
            bitrateText = String(
                localized: "\(bps / 1_000_000) Mbps", comment: "Bitrate in megabits per second.")
        } else {
            let mbps = (Double(bps) / 1_000_000.0).formatted(.number.precision(.fractionLength(1)))
            bitrateText = String(
                localized: "\(mbps) Mbps", comment: "Bitrate in megabits per second.")
        }

        return String(
            localized:
                "\(mode.pixelWidth)x\(mode.pixelHeight) | \(session.currentFrameRate.rawValue) fps | up to \(bitrateText)",
            comment:
                "Active session summary. Arguments: pixel width, pixel height, frame rate, bitrate."
        )
    }

    // MARK: - Initialization

    init(connectionID: UUID, fingerprint: Data, device: TrustedDevice, connectedSequence: UInt64) {
        self.connectionID = connectionID
        self.fingerprint = fingerprint
        self.device = device
        self.connectedSequence = connectedSequence
    }

    // MARK: - Methods

    func clearPendingDisplayConfiguration() {
        pendingDisplayConfigurationRequest = nil
        displayConfigurationTask?.cancel()
        displayConfigurationTask = nil
        displayConfigurationTaskID = nil
    }

    func clearAllTimeouts() {
        reconnectTimer.cancel()
        sessionApprovalTimer.cancel()
        permissionChangeApprovalTimer.cancel()
        sessionTerminationTimer.cancel()
        grantHandshakeTimer.cancel()
    }
}
