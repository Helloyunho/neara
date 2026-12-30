//
//  ClientController+Home.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Network
import Observation
import Security
import SwiftUI
import os

enum ConnectFlow: Equatable, Sendable {
    case connecting(name: String)
    case waitingForApproval(name: String)
    case failed(name: String, status: FriendlyStatus)
}

// MARK: - Home

extension ClientController {
    // MARK: - Private Methods

    func openPairedMac(fingerprint: Data, fallbackName: String) {
        displayConfigReconnectTask?.cancel()
        displayConfigReconnectTask = nil

        guard let device = trustedDeviceDirectory.device(fingerprint: fingerprint) else {
            let raw = "Unknown trusted host"
            connectFlow = .failed(
                name: fallbackName, status: FriendlyStatus.make(.other(raw: raw), raw: raw))
            return
        }

        let macName = device.card.deviceName

        guard trustOperationsAvailable else {
            let status: FriendlyStatus
            if case .failed(let raw) = identityState {
                status = FriendlyStatus.make(.identityFailed, raw: raw)
            } else {
                let raw = trustRemovalError ?? "Unable to connect right now."
                status = FriendlyStatus.make(.other(raw: raw), raw: raw)
            }
            connectFlow = .failed(name: macName, status: status)
            return
        }

        if provisionalRequestID != nil || pairingAttemptID != nil || isRingingDoorbell {
            abortClientPairing()
        }

        if activePeerFingerprint == fingerprint, trustedConnectionState == .connected {
            switch clientSessionState {
            case .authorized, .awaitingSessionReady:
                clearConnectFlowOnSessionAccepted()
                return

            case .awaitingApproval:
                pendingConnectMacName = macName
                connectFlow = .waitingForApproval(name: macName)
                return

            case .idle:
                pendingConnectMacName = macName
                pendingAutoSessionFingerprint = nil
                connectFlow = .connecting(name: macName)
                requestSession(capabilities: autoSessionCapabilities(for: device))
                return

            case .unavailable, .terminating: stopTrustedConnection()
            }
        } else if trustedConnectionState != .disconnected {
            stopTrustedConnection()
        }

        pendingConnectMacName = macName
        pendingAutoSessionFingerprint = fingerprint
        connectFlow = .connecting(name: macName)

        connect(to: fingerprint)
    }

    private func openNearbyUnpairedMac(serviceName: String) {
        guard let host = hostDiscovery.discoveredHosts.first(where: { $0.name == serviceName })
        else { return }

        if trustedConnectionState != .disconnected { stopTrustedConnection() }

        pendingManualPairingID = nil

        if host.doorbellPort != nil {
            pairingScannerHint = nil
            pairingFriendlyStatus = nil
            ringToPair(host: host)
        } else if canStartPairing {
            pairingScannerHint = Self.manualPairingHint
            pairingFriendlyStatus = nil
            pairingStatus = Self.manualPairingHint
            shouldPresentQRScanner = true
        }
    }

    private func openManualUnpairedMac(id: UUID) {
        guard manualMacs.contains(where: { $0.id == id }) else { return }

        if trustedConnectionState != .disconnected { stopTrustedConnection() }

        guard canStartPairing else { return }

        pendingManualPairingID = id
        pairingScannerHint = Self.manualPairingHint
        pairingFriendlyStatus = nil
        pairingStatus = Self.manualPairingHint
        shouldPresentQRScanner = true
    }

    // MARK: - Properties

    static let manualPairingHint = String(
        localized: "On your Mac, open the neara menu and choose Pair a new device...")

    var homeEntries: [HomeMacEntry] {
        let nearby = hostDiscovery.discoveredHosts.map { host in
            NearbyMac(
                serviceName: host.name, fingerprintPrefixHex: host.fingerprintPrefixHex,
                canRing: host.doorbellPort != nil)
        }

        return HomeMacList.build(
            trusted: trustedDeviceDirectory.devices, nearby: nearby, manual: manualMacs)
    }

    // MARK: - Methods

    func openMac(_ entry: HomeMacEntry) {
        switch entry.kind {
        case .paired(let fingerprint):
            openPairedMac(fingerprint: fingerprint, fallbackName: entry.name)

        case .nearbyUnpaired(let serviceName): openNearbyUnpairedMac(serviceName: serviceName)

        case .manualUnpaired(let id): openManualUnpairedMac(id: id)
        }
    }

    func cancelConnectFlow() {
        connectFlow = nil
        pendingConnectMacName = nil
        pendingAutoSessionFingerprint = nil
        stopTrustedConnection()
    }

    func addManualMac(_ mac: ManualMac) {
        if let index = manualMacs.firstIndex(where: { $0.id == mac.id }) {
            manualMacs[index] = mac
        } else {
            manualMacs.append(mac)
        }

        ManualMacStore.save(manualMacs)
    }

    func removeManualMac(id: UUID) {
        manualMacs.removeAll { $0.id == id }

        if pendingManualPairingID == id { pendingManualPairingID = nil }

        ManualMacStore.save(manualMacs)
    }

    func updateAddress(fingerprint: Data, host: String, port: UInt16) {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedHost.isEmpty, trimmedHost.utf8.count <= 255,
            !trimmedHost.contains(where: { $0.isWhitespace || $0.isNewline }), port != 0
        else { return }
        guard var device = trustedDeviceDirectory.device(fingerprint: fingerprint) else { return }

        let updatedEndpoint = ManualEndpoint(host: trimmedHost, port: port)
        guard device.manualEndpoint != updatedEndpoint else { return }
        device.manualEndpoint = updatedEndpoint

        do {
            let localFP = try localFingerprint()

            try TrustedDeviceStore.save(device, localRole: .client, localFingerprint: localFP)

            try trustedDeviceDirectory.upsert(device)
        } catch {
            NearaLog.app.error(
                "Failed to update Mac address: \(String(describing: error), privacy: .public)")
        }
    }

    func autoSessionCapabilities(for device: TrustedDevice) -> SessionCapabilities {
        var capabilities: SessionCapabilities = device.savedGrant.isEmpty ? .all : device.savedGrant
        capabilities.insert(.videoStreaming)

        if !device.preferences.audioEnabled { capabilities.remove(.audioStreaming) }

        // Sending the iPad's microphone to the Mac is switched on by hand in each
        // session, even when the Mac has granted it permanently.
        capabilities.remove(.microphone)

        return capabilities
    }

    func activeConnectFlowName() -> String? {
        switch connectFlow {
        case .connecting(let name), .waitingForApproval(let name): return name

        case .failed, nil: return nil
        }
    }

    func triggerPendingAutoSessionIfNeeded() {
        guard let pendingFingerprint = pendingAutoSessionFingerprint,
            pendingFingerprint == activePeerFingerprint
        else { return }

        pendingAutoSessionFingerprint = nil

        guard let device = trustedDeviceDirectory.device(fingerprint: pendingFingerprint) else {
            if let name = activeConnectFlowName() {
                let raw = "Unknown trusted host"
                connectFlow = .failed(
                    name: name, status: FriendlyStatus.make(.other(raw: raw), raw: raw))
                pendingConnectMacName = nil
            }
            return
        }

        requestSession(capabilities: autoSessionCapabilities(for: device))
    }

    func handleSessionAwaitingApproval() {
        if case .connecting(let name) = connectFlow {
            connectFlow = .waitingForApproval(name: name)
        }
    }

    func clearConnectFlowOnSessionAccepted() {
        connectFlow = nil
        pendingConnectMacName = nil
        pendingAutoSessionFingerprint = nil
    }

    func handleSessionDenied(_ denial: SessionDenial) {
        pendingAutoSessionFingerprint = nil

        guard let name = activeConnectFlowName() else { return }

        pendingConnectMacName = nil

        let raw = sessionStatusMessage ?? "Session denied: \(denial.reason.rawValue)"
        let issue: FriendlyIssue

        switch denial.reason {
        case .declined, .timedOut: issue = .denied
        case .busy: issue = .busy(deviceName: denial.busyDeviceName)
        case .screenRecordingMissing: issue = .screenRecordingMissing
        }

        connectFlow = .failed(name: name, status: FriendlyStatus.make(issue, raw: raw))
    }
}
