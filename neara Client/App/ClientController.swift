//
//  ClientController.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import Network
import Observation
import Security
import SwiftUI
import os

@MainActor @Observable final class ClientController {
    // MARK: - Private Properties

    private var isSceneActive = false

    // MARK: - Types

    enum ConnectionAddressSource: Equatable {
        case localNetwork
        case savedAddress
    }

    struct PendingDiscoveryConnection {
        let attemptID: UUID
        let fallbackHost: String
        let fallbackPort: UInt16
        let identity: SecIdentity
        let expectedHostFingerprint: Data
    }

    // MARK: - Properties

    let instanceID = UUID()
    let pairingConnection = PairingConnection()
    let sessionResources = SessionResources()
    let connection = NearaConnection()
    let hostDiscovery = HostDiscovery()

    @ObservationIgnored let pairingAttemptTimer = DeadlineTimer()
    @ObservationIgnored let finalizationTimer = DeadlineTimer()
    @ObservationIgnored let reconnectTimer = DeadlineTimer()
    @ObservationIgnored let sessionRequestTimer = DeadlineTimer()
    @ObservationIgnored let sessionTerminationTimer = DeadlineTimer()
    @ObservationIgnored let grantHandshakeTimer = DeadlineTimer()
    @ObservationIgnored let macUnlockTimer = DeadlineTimer()

    var localIdentity: SecIdentity?
    var localCard: PairingCard?

    var identityState: IdentityInitializationState = .idle

    var trustedDeviceDirectory = TrustedDeviceDirectory()

    var pendingRemovalFingerprint: Data?
    var isRemovingTrust = false

    var trustRemovalError: String?
    var pendingInvitation: PairingInvitation?
    var pairingStatus = ""

    var pairingFriendlyStatus: FriendlyStatus?
    var pairingScannerHint: String?
    var shouldPresentQRScanner = false

    var isRingingDoorbell = false
    var pendingManualPairingID: UUID?

    @ObservationIgnored var doorbellRingTask: Task<Void, Never>?
    @ObservationIgnored var doorbellRingID: UUID?

    var provisionalHost: PairingCard?
    var provisionalRequestID: UUID?

    var expectedFinalization: PairingFinalization?
    var completedFinalization: PairingFinalization?
    var pairingAttemptID: UUID?

    var activeAuthenticatedConnectionID: UUID?
    var activePeerFingerprint: Data?

    var trustedConnectionState: TrustedConnectionState = .disconnected
    var isVersionMismatchFailure = false

    var peerBuildInfo: NearaBuildInfo?
    var activeAddressSource: ConnectionAddressSource?
    var isConnectedOverWired = false
    var preferWiFiOnNextConnect = false
    var discoveryFallbackTask: Task<Void, Never>?
    @ObservationIgnored var transportSwitchTask: Task<Void, Never>?
    var pendingDiscoveryConnection: PendingDiscoveryConnection?
    var reconnectAttemptID: UUID?
    var expectedReconnectHandshake: ReconnectHandshake?
    var clientSessionState: ClientSessionState = .unavailable

    /// The session that just ended, so its stragglers can be dropped.
    var endedSessionDrain: EndedSessionDrain?

    var activeCapabilities: SessionCapabilities = []
    var peerSavedGrant: SessionCapabilities = []
    var pendingPermissionChangeRequestIDs: Set<UUID> = []

    var macUnlockStatus: MacUnlockStatus?
    var macUnlockPhase: MacUnlockPhase = .idle
    var macUnlockMessage: String?
    var pendingMacUnlockRequestID: UUID?

    var appliedDisplayConfiguration: DisplayConfigurationApplied?
    var rendererViewSize: CGSize = .zero

    @ObservationIgnored var lastRequestedDisplayConfiguration: DisplayConfigurationRequest?

    @ObservationIgnored var displayConfigurationDebounceTask: Task<Void, Never>?
    @ObservationIgnored var displayConfigReconnectTask: Task<Void, Never>?

    var sessionStatusMessage: String?
    var sessionVideoPipeline: SessionVideoPipeline?
    var sessionStatsCollector: SessionStatsCollector?
    var sessionAudioPipeline: SessionAudioPipeline?
    var sessionTouchSender: SessionTouchSender?
    var sessionKeyboardSender: SessionKeyboardSender?
    var sessionMicrophoneSender: SessionMicrophoneSender?
    var sessionGamepadSender: SessionGamepadSender?
    /// The one controller of the app, which App Intents reach from outside the UI.
    static let shared = ClientController()

    var sessionClipboard: ClientClipboard?
    var sessionActivity: SessionActivityController?
    var sessionFileSender: ClientFileSender?
    var sessionFileReceiver: ClientFileReceiver?
    let gameControllers = GameControllerMonitor()
    /// Why the microphone permission was last handed back; shown in session settings.
    var microphoneFailure: MicrophoneError?
    var lastKeyframeRequestContext: SessionContext?
    var lastKeyframeRequestTime: ContinuousClock.Instant?
    var manualMacs: [ManualMac] = []

    var connectFlow: ConnectFlow?
    var pendingAutoSessionFingerprint: Data?
    var pendingConnectMacName: String?

    var latestTrustedDevice: TrustedDevice? {
        trustedDeviceDirectory.devices.max { $0.pairedAt < $1.pairedAt }
    }

    var connectionRouteDescription: String? {
        let targetFingerprint =
            activePeerFingerprint ?? expectedReconnectHandshake?.hostFingerprint
            ?? latestTrustedDevice?.fingerprint

        guard let targetFingerprint else { return nil }

        if let activeAddressSource {
            switch activeAddressSource {
            case .localNetwork: return String(localized: "Found on local network")
            case .savedAddress: return String(localized: "Using saved address")
            }
        }

        if hostDiscovery.matchingHost(forFingerprint: targetFingerprint) != nil {
            return String(localized: "Found on local network")
        }

        return String(localized: "Using saved address")
    }

    var activePeerMacName: String? {
        if let fingerprint = activePeerFingerprint,
            let device = trustedDeviceDirectory.device(fingerprint: fingerprint)
        {
            return device.card.deviceName
        }

        return latestTrustedDevice?.card.deviceName
    }

    var currentPeerPreferences: DevicePreferences {
        if let fingerprint = activePeerFingerprint,
            let device = trustedDeviceDirectory.device(fingerprint: fingerprint)
        {
            return device.preferences
        }

        if let latest = latestTrustedDevice { return latest.preferences }

        return .default
    }

    var trustOperationsAvailable: Bool {
        identityState == .ready && !isRemovingTrust && trustRemovalError == nil
    }

    var canStartPairing: Bool {
        trustOperationsAvailable && pairingAttemptID == nil && provisionalRequestID == nil
            && trustedConnectionState == .disconnected
    }

    var canRequestPairing: Bool { canStartPairing && pendingInvitation != nil }

    // MARK: - Initialization

    init() {
        NearaLog.app.info(
            "ClientController created: \(self.instanceID.uuidString, privacy: .public)")

        manualMacs = ManualMacStore.load()

        SessionActivityController.endStaleActivities()
        SessionActivityEnder.perform = { [weak self] in self?.disconnectSession() }

        gameControllers.start()

        hostDiscovery.onHostsChanged = { [weak self] in
            self?.resolvePendingDiscoveryConnectionIfPossible()
            self?.scheduleWiredUpgradeIfAvailable()
        }
    }

    // MARK: - Methods

    func setSceneActive(_ active: Bool) {
        isSceneActive = active
        updateHostDiscoveryState()
    }

    func updateHostDiscoveryState() {
        // Keep Bonjour browsing active while foregrounded so plugging in a
        // USB-C cable mid-session is detected for automatic Wi-Fi -> Wired upgrade.
        if isSceneActive { hostDiscovery.start() } else { hostDiscovery.stop() }
    }
}
