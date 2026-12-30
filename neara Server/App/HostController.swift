//
//  HostController.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import AppKit
import CoreGraphics
import CoreHID
import CoreMedia
import CoreVideo
import Foundation
import Observation
import ScreenCaptureKit
import Security
import SwiftUI
import os

enum LocalCaptureError: Error { case displayNotFound }

nonisolated final class AllowedClientFingerprintStore: @unchecked Sendable {
    private let lock = NSLock()

    private var trustedFingerprints: Set<Data> = []
    private var provisionalFingerprint: Data?

    func setTrusted(_ fingerprints: Set<Data>) {
        lock.lock()
        defer { lock.unlock() }
        trustedFingerprints = fingerprints
    }

    func setProvisional(_ fingerprint: Data?) {
        lock.lock()
        defer { lock.unlock() }
        provisionalFingerprint = fingerprint
    }

    func snapshot() -> Set<Data> {
        lock.lock()
        defer { lock.unlock() }

        var result = trustedFingerprints
        if let provisionalFingerprint { result.insert(provisionalFingerprint) }
        return result
    }
}

@MainActor @Observable final class HostController {
    // MARK: - Types

    typealias PendingPermissionChange = HostPeer.PendingPermissionChange

    // MARK: - Properties

    let instanceID = UUID()
    let invitationManager: PairingInvitationManager
    let pairingServer: PairingServer
    let permissionStatus = MacPermissionStatus()
    let macUnlock = MacUnlockManager()
    let microphoneDriver = MicrophoneDriverInstaller()
    let microphoneOutput = MicrophoneDeviceOutput()
    let server = NearaServer()

    @ObservationIgnored let settings: HostSettings
    @ObservationIgnored let provisionalTimer = DeadlineTimer()
    @ObservationIgnored let doorbellListener = PairingDoorbellListener()
    @ObservationIgnored let allowedClientFingerprints = AllowedClientFingerprintStore()
    @ObservationIgnored let permissionPromptNotifier = PermissionPromptNotifier()

    var peers: [UUID: HostPeer] = [:]

    /// Unlock throttling per trusted device, so reconnecting
    /// does not clear a lockout.
    @ObservationIgnored var unlockAuthorizers: [Data: MacUnlockAuthorizer] = [:]
    @ObservationIgnored var peerRouter = HostPeerRouter()
    @ObservationIgnored let clipboard = HostClipboard()
    @ObservationIgnored var nextPeerSequence: UInt64 = 0
    @ObservationIgnored var pendingSessionEndTasks: [Data: Task<Void, Never>] = [:]
    @ObservationIgnored var pendingSessionEndTaskIDs: [Data: UUID] = [:]

    var activeSessionPeers: [HostPeer] {
        peers.values.filter(\.isInSession).sorted {
            if $0.sessionStartedSequence != $1.sessionStartedSequence {
                return $0.sessionStartedSequence < $1.sessionStartedSequence
            }
            return $0.connectedSequence < $1.connectedSequence
        }
    }

    var activeSessions: [ActiveSessionSummary] {
        activeSessionPeers.map { peer in
            ActiveSessionSummary(
                connectionID: peer.connectionID, fingerprint: peer.fingerprint,
                deviceName: peer.session?.peer.card.deviceName ?? peer.device.card.deviceName)
        }
    }

    var mostRecentPeer: HostPeer? {
        peers.values.max { $0.connectedSequence < $1.connectedSequence }
    }

    var mostRecentVerifiedPeer: HostPeer? {
        peers.values.filter(\.isVerified).max { $0.connectedSequence < $1.connectedSequence }
    }

    var mostRecentActiveSessionPeer: HostPeer? {
        peers.values.filter(\.isInSession).max {
            if $0.sessionStartedSequence != $1.sessionStartedSequence {
                return $0.sessionStartedSequence < $1.sessionStartedSequence
            }
            return $0.connectedSequence < $1.connectedSequence
        }
    }

    /// Compatibility shim: returns the most recent peer's connection ID.
    var activeAuthenticatedConnectionID: UUID? {
        mostRecentActiveSessionPeer?.connectionID ?? mostRecentVerifiedPeer?.connectionID
            ?? mostRecentPeer?.connectionID
    }

    var localIdentity: SecIdentity?
    var localCard: PairingCard?

    var identityState: IdentityInitializationState = .idle
    var unlockIdentityRetryObserver: NSObjectProtocol?
    var screenParametersObserver: NSObjectProtocol?
    var screensWakeObserver: NSObjectProtocol?

    var trustedDeviceDirectory = TrustedDeviceDirectory()

    var pendingRemovalFingerprint: Data?
    var isRemovingTrust = false

    var trustRemovalError: String?
    var bootstrapOperationID: UUID?
    var pendingPairingRequest: PendingPairingRequest?
    var invitationString = ""

    var provisionalPeer: PairingCard?
    var completedFinalization: PairingFinalization?

    var provisionalRequestID: UUID?
    var isPreparingConnection = false

    var authenticatedProvisionalRequestID: UUID?

    var provisionalConnectionID: UUID?
    var provisionalUsesSecondaryChannel = false

    var provisionalSecondaryConnectionID: UUID?

    @ObservationIgnored var doorbellLimiter = PairingDoorbellLimiter(
        minimumInterval: .seconds(10), maximumPerHour: 30, maximumPerSourcePerHour: 10)

    var doorbellPort: UInt16?
    var shouldPresentPairingWindow = false

    var shouldPresentWelcomeWindow = false
    var trustedConnectionState: TrustedConnectionState = .disconnected
    var isVersionMismatchFailure = false

    var listenerAttemptID: UUID?
    var approvalLedger = ApprovalLedger()

    var trustOperationsAvailable: Bool {
        identityState == .ready && !isRemovingTrust && trustRemovalError == nil
    }

    var canStartPairing: Bool {
        trustOperationsAvailable && localCard != nil && localIdentity != nil
            && bootstrapOperationID == nil && !pairingServer.isRunning
            && provisionalRequestID == nil && !isPreparingConnection
    }

    var latestTrustedDevice: TrustedDevice? {
        trustedDeviceDirectory.devices.max { $0.pairedAt < $1.pairedAt }
    }

    var activePeerDeviceName: String? {
        mostRecentActiveSessionPeer?.session?.peer.card.deviceName ?? mostRecentActiveSessionPeer?
            .device.card.deviceName ?? mostRecentVerifiedPeer?.device.card.deviceName
            ?? mostRecentPeer?.device.card.deviceName ?? latestTrustedDevice?.card.deviceName
    }

    // MARK: - Initialization

    init(settings: HostSettings? = nil) {
        self.settings = settings ?? HostSettings()

        let manager = PairingInvitationManager()

        invitationManager = manager

        pairingServer = PairingServer(invitationManager: manager)

        macUnlock.onStateChanged = { [weak self] in self?.broadcastMacUnlockStatus() }

        clipboard.onChange = { [weak self] text in self?.broadcastClipboard(text) }

        permissionPromptNotifier.onAnswer = { [weak self] requestID, connectionID, answer in
            self?.resolveApproval(id: requestID, connectionID: connectionID, answer: answer)
        }

        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleScreenParametersChanged() }
        }

        screensWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleScreenParametersChanged() }
        }

        NearaLog.app.info("HostController created: \(self.instanceID.uuidString, privacy: .public)")
    }

    isolated deinit {
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
        }
        if let screensWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(screensWakeObserver)
        }
        if let unlockIdentityRetryObserver {
            DistributedNotificationCenter.default().removeObserver(unlockIdentityRetryObserver)
        }
    }

    // MARK: - Methods

    func peer(for connectionID: UUID) -> HostPeer? { peers[connectionID] }

    func peer(forFingerprint fingerprint: Data) -> HostPeer? {
        guard let connectionID = peerRouter.connectionID(for: fingerprint) else { return nil }

        return peers[connectionID]
    }

    func liveSessionGrant(for fingerprint: Data) -> SessionGrant? {
        peer(forFingerprint: fingerprint)?.activeGrant
    }

    func syncAllowedClientFingerprints() {
        let fingerprints = Set(trustedDeviceDirectory.devices.map(\.fingerprint))
        allowedClientFingerprints.setTrusted(fingerprints)
    }
}
