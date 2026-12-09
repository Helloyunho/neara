//
//  HostController+Pairing.swift
//  neara Server
//
//  Created by Helloyunho on 12/5/26.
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
import UserNotifications
import os

// MARK: - Pairing

extension HostController {
    // MARK: - Private Methods

    private func postDoorbellPairingNotification(deviceName: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }

        Task { @MainActor in
            let center = UNUserNotificationCenter.current()

            do {
                let settings = await center.notificationSettings()
                let authorized: Bool

                switch settings.authorizationStatus {
                case .authorized, .provisional: authorized = true

                case .notDetermined:
                    authorized = try await center.requestAuthorization(options: [.alert, .sound])

                default: authorized = false
                }

                guard authorized else { return }

                let content = UNMutableNotificationContent()
                content.title = String(localized: "Pairing request")
                content.body = String(
                    localized: "\(deviceName) wants to pair",
                    comment: "Notification body. The argument is the device's name.")
                content.sound = .default

                let notificationRequest = UNNotificationRequest(
                    identifier: "neara.doorbell.pairing", content: content, trigger: nil)

                try await center.add(notificationRequest)
            } catch {
                NearaLog.pairing.error(
                    "Doorbell: Unable to post notification: \(String(describing: error), privacy: .public)"
                )
            }
        }
    }

    private func handleBootstrapServerEvent(_ event: PairingServerEvent, operationID: UUID) {
        guard bootstrapOperationID == operationID else { return }

        switch event {
        case .pendingRequest(let request):
            guard trustOperationsAvailable, provisionalRequestID == nil else {
                stopBootstrapPairing()
                return
            }

            pendingPairingRequest = request
            invitationString = ""

        case .stopped(let requestID, let reason):
            bootstrapOperationID = nil

            pendingPairingRequest = nil
            invitationString = ""

            NearaLog.pairing.info(
                "Bootstrap stopped: \(String(describing: reason), privacy: .public)")

            let responseWasSubmitted: Bool

            if case .responseSubmitted = reason {
                responseWasSubmitted = true
            } else {
                responseWasSubmitted = false
            }

            if PairingLifecyclePolicy.shouldAbortProvisional(
                bootstrapRequestID: requestID, provisionalRequestID: provisionalRequestID,
                responseWasSubmitted: responseWasSubmitted)
            {
                abortProvisionalPairing()
            }
        }
    }

    private func stopBootstrapPairing() {
        bootstrapOperationID = nil

        pendingPairingRequest = nil
        invitationString = ""

        pairingServer.stop()
        invitationManager.invalidate()
    }

    private func handleProvisionalAuthenticated(
        connectionID: UUID, peerFingerprint: Data, requestID: UUID, isSecondary: Bool
    ) -> Bool {
        guard provisionalRequestID == requestID, let provisionalPeer,
            peerFingerprint == provisionalPeer.certificateFingerprint, trustOperationsAvailable,
            provisionalTimer.isBeforeDeadline
        else { return false }

        if isSecondary {
            provisionalSecondaryConnectionID = connectionID
        } else {
            provisionalConnectionID = connectionID
        }
        authenticatedProvisionalRequestID = requestID
        completedFinalization = nil

        NearaLog.pairing.info("Client identity authenticated")
        return true
    }

    private func handleProvisionalMessage(
        _ message: StreamMessage, connectionID: UUID, expectedRequestID: UUID
    ) {
        guard message.type == .pairingFinalize else { return }

        do {
            guard !message.payload.isEmpty, message.payload.count <= 4096 else {
                throw PairingFinalizationError.invalidMessage
            }

            let finalization = try JSONDecoder().decode(
                PairingFinalization.self, from: message.payload)

            guard finalization.requestID == expectedRequestID else {
                throw PairingFinalizationError.identityMismatch
            }

            try finalizePeer(finalization, connectionID: connectionID)
        } catch { abortProvisionalPairing() }
    }

    private func handleProvisionalServerEvent(_ event: NearaServerEvent, requestID: UUID) {
        switch event {
        case .listenerReady:
            guard provisionalRequestID == requestID, isPreparingConnection,
                pairingServer.pendingRequest?.requestID == requestID, trustOperationsAvailable,
                provisionalTimer.isBeforeDeadline
            else {
                if provisionalRequestID == requestID, !provisionalTimer.isBeforeDeadline {
                    abortProvisionalPairing()
                }
                return
            }

            do {
                try pairingServer.respond(to: requestID, decision: .approved)
                isPreparingConnection = false
                NearaLog.pairing.info("Approval submitted; awaiting mutual TLS")
            } catch { abortProvisionalPairing() }

        case .authenticated(let connectionID, let peerFingerprint):
            if provisionalConnectionID != nil {
                server.close(connectionID: connectionID, reason: .cancelled)
                return
            }

            if !handleProvisionalAuthenticated(
                connectionID: connectionID, peerFingerprint: peerFingerprint, requestID: requestID,
                isSecondary: false)
            {
                abortProvisionalPairing()
            }

        case .message(let message, let connectionID):
            guard provisionalConnectionID == connectionID,
                provisionalRequestID == requestID || completedFinalization?.requestID == requestID
            else { return }

            handleProvisionalMessage(
                message, connectionID: connectionID, expectedRequestID: requestID)

        case .terminated(let connectionID, _, let reason):
            if provisionalRequestID == requestID {
                if let connectionID, let activeID = provisionalConnectionID,
                    activeID != connectionID
                {
                    return
                }

                NearaLog.pairing.info(
                    "Transport terminated: \(String(describing: reason), privacy: .public)")
                abortProvisionalPairing()
                return
            }

            guard completedFinalization?.requestID == requestID,
                connectionID == nil || provisionalConnectionID == connectionID
            else { return }

            provisionalConnectionID = nil
            completedFinalization = nil
            server.stop()
            ensureListening()
        }
    }

    private func startProvisionalTimeout(requestID: UUID) {
        provisionalTimer.arm(duration: .seconds(15)) { [weak self] in
            guard let self, self.provisionalRequestID == requestID else { return }

            NearaLog.pairing.error("Provisional pairing timed out")

            self.abortProvisionalPairing()
        }
    }

    private func finalizePeer(_ finalization: PairingFinalization, connectionID: UUID) throws {
        let expectedConnectionID =
            provisionalUsesSecondaryChannel
            ? provisionalSecondaryConnectionID : provisionalConnectionID

        guard expectedConnectionID == connectionID else {
            throw PairingFinalizationError.invalidState
        }
        try finalization.validate()

        guard trustOperationsAvailable else { throw PairingFinalizationError.invalidState }

        // Handle duplicate finalization.
        if let completedFinalization {
            guard completedFinalization == finalization else {
                throw PairingFinalizationError.identityMismatch
            }

            try sendFinalizationAck(completedFinalization, connectionID: connectionID)

            NearaLog.pairing.info("Duplicate finalization acknowledged")
            return
        }

        guard provisionalTimer.isBeforeDeadline else { throw PairingFinalizationError.invalidState }

        // Original trust validation.
        guard let provisionalPeer, let localCard, let requestID = provisionalRequestID,
            authenticatedProvisionalRequestID == requestID,
            finalization.requestID == requestID,
            finalization.hostFingerprint == localCard.certificateFingerprint,
            finalization.clientFingerprint == provisionalPeer.certificateFingerprint
        else { throw PairingFinalizationError.identityMismatch }

        let fingerprint = try localFingerprint()

        let trustedDevice = TrustedDevice(
            card: provisionalPeer, localCertificateFingerprint: fingerprint,
            pairingRequestID: finalization.requestID, pairedAt: Date(),
            savedGrant: [.videoStreaming])

        try TrustedDeviceStore.save(trustedDevice, localRole: .host, localFingerprint: fingerprint)

        try trustedDeviceDirectory.upsert(trustedDevice)
        syncAllowedClientFingerprints()

        // Remember the completed operation.
        completedFinalization = finalization

        self.provisionalPeer = nil
        provisionalRequestID = nil
        authenticatedProvisionalRequestID = nil

        allowedClientFingerprints.setProvisional(nil)

        provisionalTimer.cancel()

        isPreparingConnection = false

        stopBootstrapPairing()

        try sendFinalizationAck(finalization, connectionID: connectionID)

        NearaLog.pairing.info("Peer trust finalized")
    }

    private func sendFinalizationAck(_ finalization: PairingFinalization, connectionID: UUID) throws
    {
        let expectedConnectionID =
            provisionalUsesSecondaryChannel
            ? provisionalSecondaryConnectionID : provisionalConnectionID

        guard expectedConnectionID == connectionID else {
            throw PairingFinalizationError.invalidState
        }

        let payload = try JSONEncoder().encode(finalization)
        let message = StreamMessage.control(.pairingFinalizeAck, payload: payload)
        server.send(message.serialize(), on: connectionID)
    }

    // MARK: - Methods

    static func isScreenLocked() -> Bool {
        guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }

        if let locked = dictionary["CGSSessionScreenIsLocked"] as? Bool { return locked }
        if let lockedNumber = dictionary["CGSSessionScreenIsLocked"] as? NSNumber {
            return lockedNumber.boolValue
        }

        return false
    }

    func startDoorbellListener() {
        guard !doorbellListener.isRunning else { return }

        do {
            try doorbellListener.start(
                onReady: { [weak self] port in
                    guard let self else { return }

                    self.doorbellPort = port
                    self.server.updateBonjourDoorbellPort(port)
                },
                onRequest: { [weak self] request, source in
                    self?.handleDoorbellRequest(request, source: source) ?? .busy
                })
        } catch {
            NearaLog.pairing.error(
                "Doorbell: Unable to start listener: \(String(describing: error), privacy: .public)"
            )
        }
    }

    func stopDoorbellListener() {
        doorbellListener.stop()
        doorbellPort = nil
        server.updateBonjourDoorbellPort(nil)
    }

    func handleDoorbellRequest(
        _ request: PairingDoorbellRequest, source: String = "unknown"
    ) -> PairingDoorbellOutcome {
        if Self.isScreenLocked() {
            NearaLog.pairing.warning("Doorbell: Rejected (screen locked)")
            return .screenLocked
        }

        guard canStartPairing else {
            NearaLog.pairing.warning("Doorbell: Rejected (pairing busy or unavailable)")
            return .busy
        }

        guard doorbellLimiter.admit(source: source, now: ContinuousClock().now) else {
            NearaLog.pairing.warning("Doorbell: Rejected (rate limited)")
            return .rateLimited
        }

        startPairing()

        guard pairingServer.isRunning else { return .busy }

        shouldPresentPairingWindow = true
        NSApp?.activate(ignoringOtherApps: true)

        postDoorbellPairingNotification(deviceName: request.deviceName)

        NearaLog.pairing.info("Doorbell: Accepted request from \(request.deviceName)")
        return .accepted
    }

    func startPairing() {
        guard canStartPairing, let localCard, let localIdentity else { return }

        let operationID = UUID()

        do {
            let invitation = try invitationManager.create(hostCard: localCard)

            bootstrapOperationID = operationID

            let configuration = PairingServerConfiguration(
                operationID: operationID, invitationID: invitation.invitationID,

                onEvent: { [weak self] event in
                    self?.handleBootstrapServerEvent(event, operationID: operationID)
                })

            try pairingServer.start(identity: localIdentity, configuration: configuration)

            invitationString = try invitation.pairingString()

        } catch {
            stopBootstrapPairing()

            NearaLog.pairing.error(
                "Unable to start pairing: \(String(describing: error), privacy: .public)")
        }
    }

    func cancelPairing() {
        if provisionalRequestID != nil || isPreparingConnection {
            abortProvisionalPairing()
            return
        }

        stopBootstrapPairing()
    }

    func rejectPairingRequest(requestID: UUID) {
        guard bootstrapOperationID != nil,
            pairingServer.phase == .awaitingApproval,
            pairingServer.pendingRequest?.requestID == requestID,
            provisionalRequestID == nil
        else { return }

        do {
            try pairingServer.respond(to: requestID, decision: .rejected)
        } catch {
            stopBootstrapPairing()

            NearaLog.pairing.error(
                "Rejection failed: \(String(describing: error), privacy: .public)")
        }
    }

    func abortProvisionalPairing() {
        provisionalTimer.cancel()

        let usedSecondary = provisionalUsesSecondaryChannel
        let secondaryConnID = provisionalSecondaryConnectionID

        provisionalRequestID = nil
        provisionalPeer = nil

        authenticatedProvisionalRequestID = nil
        provisionalUsesSecondaryChannel = false
        provisionalSecondaryConnectionID = nil

        isPreparingConnection = false
        completedFinalization = nil

        allowedClientFingerprints.setProvisional(nil)

        if usedSecondary {
            if let secondaryConnID {
                server.close(connectionID: secondaryConnID, reason: .cancelled)
            }
        } else {
            provisionalConnectionID = nil
            server.stop()
        }

        stopBootstrapPairing()

        NearaLog.pairing.info("Provisional trust discarded")

        if !usedSecondary { ensureListening() }
    }

    func prepareApprovedConnection(for request: PendingPairingRequest) {
        guard let localIdentity, provisionalRequestID == nil, !isPreparingConnection,
            trustOperationsAvailable, pairingServer.pendingRequest?.requestID == request.requestID,
            bootstrapOperationID != nil, pairingServer.phase == .awaitingApproval,
            pairingServer.pendingRequest == request
        else { return }

        if let lingeringSecondary = provisionalSecondaryConnectionID {
            server.close(connectionID: lingeringSecondary, reason: .cancelled)
            provisionalSecondaryConnectionID = nil
        }

        let requestID = request.requestID

        provisionalPeer = request.clientCard
        provisionalRequestID = requestID
        provisionalSecondaryConnectionID = nil

        isPreparingConnection = true

        startProvisionalTimeout(requestID: requestID)

        if listenerAttemptID != nil {
            provisionalUsesSecondaryChannel = true
            allowedClientFingerprints.setProvisional(request.clientCard.certificateFingerprint)

            do {
                try pairingServer.respond(to: requestID, decision: .approved)

                isPreparingConnection = false

                NearaLog.pairing.info("Approval submitted; awaiting mutual TLS")
            } catch { abortProvisionalPairing() }

            return
        }

        provisionalUsesSecondaryChannel = false

        let configuration = NearaServerConfiguration(
            sendsInitialDiagnostic: true,

            onEvent: { [weak self] event in
                self?.handleProvisionalServerEvent(event, requestID: requestID)
            })

        do {
            try server.start(
                port: ManualMac.defaultPort, identity: localIdentity,
                expectedClientFingerprint: request.clientCard.certificateFingerprint,
                configuration: configuration)

        } catch { abortProvisionalPairing() }
    }

    func handleProvisionalSecondaryAuthenticated(connectionID: UUID, peerFingerprint: Data) {
        guard provisionalUsesSecondaryChannel, let requestID = provisionalRequestID,
            provisionalSecondaryConnectionID == nil
        else {
            server.close(connectionID: connectionID, reason: .cancelled)
            return
        }

        guard
            handleProvisionalAuthenticated(
                connectionID: connectionID, peerFingerprint: peerFingerprint, requestID: requestID,
                isSecondary: true)
        else {
            server.close(connectionID: connectionID, reason: .cancelled)
            return
        }
    }

    func handleProvisionalSecondaryMessage(_ message: StreamMessage, connectionID: UUID) {
        guard provisionalUsesSecondaryChannel, provisionalSecondaryConnectionID == connectionID,
            let expectedRequestID = provisionalRequestID ?? completedFinalization?.requestID
        else { return }

        handleProvisionalMessage(
            message, connectionID: connectionID, expectedRequestID: expectedRequestID)
    }

    func handleProvisionalSecondaryTerminated(connectionID: UUID) {
        guard provisionalUsesSecondaryChannel, provisionalSecondaryConnectionID == connectionID
        else { return }

        if provisionalRequestID != nil {
            NearaLog.pairing.info("Secondary provisional transport terminated")
            abortProvisionalPairing()
            return
        }

        provisionalSecondaryConnectionID = nil
        provisionalUsesSecondaryChannel = false
        completedFinalization = nil
    }
}
