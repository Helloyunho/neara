//
//  ClientController+Pairing.swift
//  neara
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Network
import Observation
import Security
import SwiftUI
import os

// MARK: - Pairing

extension ClientController {
    // MARK: - Private Methods

    private func handleDoorbellReply(_ reply: PairingDoorbellReply) {
        switch reply.outcome {
        case .accepted:
            pairingFriendlyStatus = nil
            pairingStatus = String(localized: "Scan the pairing code on your Mac.")
            shouldPresentQRScanner = true

        case .screenLocked:
            let reason = String(localized: "Unlock your Mac and try again.")
            pairingStatus = reason
            pairingFriendlyStatus = FriendlyStatus.make(
                .pairingCodeUnavailable(reason: reason), raw: "doorbell:screenLocked")

        case .busy:
            let reason = String(localized: "Your Mac is already pairing.")
            pairingStatus = reason
            pairingFriendlyStatus = FriendlyStatus.make(
                .pairingCodeUnavailable(reason: reason), raw: "doorbell:busy")

        case .rateLimited:
            let reason = String(localized: "Too many requests, try again shortly.")
            pairingStatus = reason
            pairingFriendlyStatus = FriendlyStatus.make(
                .pairingCodeUnavailable(reason: reason), raw: "doorbell:rateLimited")
        }
    }

    private func handlePairingResult(_ result: PairingConnectionResult, attemptID: UUID) {
        guard pairingAttemptID == attemptID else { return }
        guard trustOperationsAvailable, let pendingInvitation, let localCard else {
            abortClientPairing()

            return
        }
        guard pairingAttemptTimer.isBeforeDeadline else {
            abortClientPairing()

            pairingStatus = String(localized: "Pairing request timed out.")

            return
        }

        switch result {
        case .failed(let failure):
            let hostName = pendingInvitation.hostCard.deviceName
            abortClientPairing()

            let raw = pairingFailureDescription(failure)
            pairingStatus = raw
            switch failure {
            case .authenticationTimedOut, .responseTimedOut, .connectionFailed:
                pairingFriendlyStatus = FriendlyStatus.make(
                    .unreachable(macName: hostName), raw: "\(raw) (\(failure))")
            case .receiveFailed, .unexpectedEOF:
                pairingFriendlyStatus = FriendlyStatus.make(
                    .connectionLost(macName: hostName), raw: "\(raw) (\(failure))")
            default:
                pairingFriendlyStatus = FriendlyStatus.make(
                    .other(raw: raw), raw: "\(raw) (\(failure))")
            }

            NearaLog.pairing.error(
                "Bootstrap failed: \(String(describing: failure), privacy: .public)")

        case .decision(let response):
            guard response.invitationID == pendingInvitation.invitationID else {
                abortClientPairing()

                pairingStatus = String(localized: "Invalid pairing response.")

                return
            }

            pairingAttemptTimer.cancel()
            pairingAttemptID = nil

            let hostCard = pendingInvitation.hostCard

            self.pendingInvitation = nil

            switch response.decision {
            case .approved:
                provisionalHost = hostCard
                provisionalRequestID = response.requestID
                expectedFinalization = PairingFinalization(
                    version: 1,

                    requestID: response.requestID,

                    hostFingerprint: hostCard.certificateFingerprint,

                    clientFingerprint: localCard.certificateFingerprint)

                pairingStatus = String(localized: "Authenticating...")

                connectToProvisionalHost()

            case .rejected:
                provisionalHost = nil
                provisionalRequestID = nil
                expectedFinalization = nil

                pairingStatus = String(localized: "Pairing rejected.")
                pairingFriendlyStatus = FriendlyStatus.make(
                    .denied, raw: "Pairing rejected by host.")
            }
        }
    }

    private func pairingFailureDescription(_ failure: PairingConnectionFailure) -> String {
        switch failure {
        case .authenticationTimedOut: return String(localized: "Secure connection timed out.")

        case .responseTimedOut: return String(localized: "Your Mac took too long to respond.")

        case .invalidALPN: return String(localized: "Incompatible pairing protocol.")

        case .connectionFailed: return String(localized: "Unable to connect to your Mac.")

        case .requestFailed: return String(localized: "Unable to prepare the pairing request.")

        case .sendFailed: return String(localized: "Unable to send the pairing request.")

        case .receiveFailed: return String(localized: "The pairing connection was interrupted.")

        case .invalidResponse:
            return String(localized: "Your Mac sent an invalid pairing response.")

        case .truncatedResponse: return String(localized: "The pairing response was incomplete.")

        case .unexpectedEOF: return String(localized: "Your Mac disconnected before responding.")

        case .cancelled: return String(localized: "The pairing connection was closed.")
        }
    }

    private func connectToProvisionalHost() {
        guard trustOperationsAvailable, let provisionalHost, let requestID = provisionalRequestID,
            let localIdentity, let host = provisionalHost.host,
            provisionalHost.port == ManualMac.defaultPort
        else {
            abortClientPairing()

            pairingStatus = String(localized: "Invalid connection information")

            return
        }

        let configuration = NearaConnectionConfiguration(onEvent: { [weak self] event in
            self?.handleProvisionalConnectionEvent(event, requestID: requestID)
        })

        startFinalizationTimeout(requestID: requestID)

        do {
            try connection.connect(
                to: DebugHostOverride.resolve(host), port: ManualMac.defaultPort,
                identity: localIdentity,
                expectedHostFingerprint: provisionalHost.certificateFingerprint,
                configuration: configuration)

        } catch {
            abortClientPairing()

            pairingStatus = String(localized: "Unable to connect to your Mac.")

            NearaLog.pairing.error(
                "Connection failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func handleProvisionalConnectionEvent(_ event: NearaConnectionEvent, requestID: UUID) {
        switch event {
        case .authenticated(let connectionID):
            guard provisionalRequestID == requestID, provisionalHost != nil,
                trustOperationsAvailable
            else { return }

            guard finalizationTimer.isBeforeDeadline else {
                abortClientPairing()

                pairingStatus = String(localized: "Pairing authentication timed out.")

                return
            }

            activeAuthenticatedConnectionID = connectionID

            do {
                pairingStatus = String(localized: "Finalizing pairing...")

                try sendPairingFinalization()

            } catch { abortClientPairing() }

        case .videoDropped: return

        case .message(let message, let connectionID):
            guard activeAuthenticatedConnectionID == connectionID,
                provisionalRequestID == requestID || completedFinalization?.requestID == requestID
            else { return }

            switch message.type {
            case .pairingFinalizeAck:
                do {
                    guard !message.payload.isEmpty, message.payload.count <= 4096 else {
                        throw PairingFinalizationError.invalidMessage
                    }

                    let acknowledgment = try JSONDecoder().decode(
                        PairingFinalization.self, from: message.payload)

                    guard acknowledgment.requestID == requestID else {
                        throw PairingFinalizationError.identityMismatch
                    }

                    try finalizeHost(acknowledgment, connectionID: connectionID)

                } catch { abortClientPairing() }

            case .diagnostic: break

            default: break
            }

        case .terminated(let connectionID, let wasAuthenticated, let reason):
            if provisionalRequestID == requestID {
                let hostName =
                    provisionalHost?.deviceName
                    ?? String(
                        localized: "your Mac",
                        comment: "Stands in for the Mac's name when it is unknown.")
                NearaLog.pairing.info(
                    "Transport terminated: \(String(describing: reason), privacy: .public)")

                abortClientPairing()

                if case .unsupportedProtocolVersion(let peer, let local) = reason {
                    let message = NearaTransportError.versionMismatchMessage(
                        peerVersion: peer, localVersion: local, localRole: .client)
                    pairingStatus = message
                    pairingFriendlyStatus = FriendlyStatus.make(
                        .versionMismatch(peer: peer, local: local), raw: message)
                } else {
                    let raw =
                        wasAuthenticated
                        ? "Pairing connection interrupted (\(reason))."
                        : "Unable to connect securely to your Mac (\(reason))."
                    pairingStatus =
                        wasAuthenticated
                        ? String(localized: "Pairing connection interrupted.")
                        : String(localized: "Unable to connect securely to your Mac.")
                    pairingFriendlyStatus = FriendlyStatus.make(
                        wasAuthenticated
                            ? .connectionLost(macName: hostName) : .unreachable(macName: hostName),
                        raw: raw)
                }

                return
            }

            guard activeAuthenticatedConnectionID == connectionID,
                completedFinalization?.requestID == requestID
            else { return }

            activeAuthenticatedConnectionID = nil
            completedFinalization = nil
        }
    }

    private func sendPairingFinalization() throws {
        guard let finalization = expectedFinalization, provisionalHost != nil,
            provisionalRequestID == finalization.requestID
        else { throw PairingFinalizationError.invalidState }
        guard let connectionID = activeAuthenticatedConnectionID else {
            throw SessionAuthorizationError.invalidState
        }

        try finalization.validate()
        let payload = try JSONEncoder().encode(finalization)
        let message = StreamMessage.control(.pairingFinalize, payload: payload)
        connection.send(message.serialize(), on: connectionID)
    }

    private func finalizeHost(_ acknowledgment: PairingFinalization, connectionID: UUID) throws {
        try acknowledgment.validate()

        guard trustOperationsAvailable, activeAuthenticatedConnectionID == connectionID else {
            throw PairingFinalizationError.invalidState
        }

        // MARK: - Idempotent acknowledgment handling

        if let completedFinalization {
            let savedPairingRequestID =
                trustedDeviceDirectory.device(fingerprint: acknowledgment.hostFingerprint)?
                .pairingRequestID ?? latestTrustedDevice?.pairingRequestID

            guard completedFinalization == acknowledgment,
                savedPairingRequestID == acknowledgment.requestID
            else { throw PairingFinalizationError.identityMismatch }

            NearaLog.pairing.info("Duplicate acknowledgment ignored")

            return
        }

        guard finalizationTimer.isBeforeDeadline else {
            throw PairingFinalizationError.invalidState
        }

        // MARK: - First successful finalization

        guard let expectedFinalization, let provisionalHost,
            provisionalRequestID == acknowledgment.requestID, acknowledgment == expectedFinalization
        else { throw PairingFinalizationError.identityMismatch }

        let fingerprint = try localFingerprint()

        let matchedManualMac: ManualMac?
        if let pendingManualPairingID {
            matchedManualMac = manualMacs.first { $0.id == pendingManualPairingID }
        } else {
            matchedManualMac = nil
        }

        let manualEndpoint = matchedManualMac.map { ManualEndpoint(host: $0.host, port: $0.port) }

        let trustedDevice = TrustedDevice(
            card: provisionalHost, localCertificateFingerprint: fingerprint,
            pairingRequestID: acknowledgment.requestID, pairedAt: Date(),
            savedGrant: [.videoStreaming], manualEndpoint: manualEndpoint)

        try TrustedDeviceStore.save(
            trustedDevice, localRole: .client, localFingerprint: fingerprint)

        try trustedDeviceDirectory.upsert(trustedDevice)
        peerSavedGrant = latestTrustedDevice?.savedGrant ?? []

        if let matchedManualMac { removeManualMac(id: matchedManualMac.id) }
        pendingManualPairingID = nil
        pairingScannerHint = nil

        completedFinalization = acknowledgment

        self.provisionalHost = nil
        self.expectedFinalization = nil

        provisionalRequestID = nil

        finalizationTimer.cancel()

        pairingFriendlyStatus = nil
        pairingStatus = String(localized: "Paired successfully!")

        NearaLog.pairing.info("Host trust finalized")

        // Close the pairing transport ourselves. The Mac treats our
        // close as the end of pairing; with concurrent sessions it may
        // keep its server up (another iPad is streaming) and never close
        // this connection, which would leave `connection` busy and make
        // the first trusted connect fail with `alreadyRunning`.
        activeAuthenticatedConnectionID = nil
        connection.disconnect()
    }

    private func startFinalizationTimeout(requestID: UUID) {
        finalizationTimer.arm(duration: .seconds(10)) { [weak self] in
            guard let self, self.provisionalRequestID == requestID else { return }

            self.abortClientPairing()

            self.pairingStatus = String(localized: "Pairing authentication timed out.")
        }
    }

    private func startPairingAttemptTimeout(attemptID: UUID) {
        pairingAttemptTimer.arm(duration: .seconds(70)) { [weak self] in
            guard let self, self.pairingAttemptID == attemptID else { return }

            self.abortClientPairing()

            self.pairingStatus = String(localized: "Pairing request timed out.")
        }
    }

    // MARK: - Methods

    func ringToPair(host: DiscoveredHost) {
        guard canStartPairing, !isRingingDoorbell else { return }

        let deviceName = localCard?.deviceName ?? "device"

        pendingManualPairingID = nil
        pairingScannerHint = nil
        pairingFriendlyStatus = nil

        isRingingDoorbell = true
        pairingStatus = String(
            localized: "Contacting \(host.name)...", comment: "The argument is the Mac's name.")

        let ringID = UUID()
        doorbellRingID = ringID

        doorbellRingTask?.cancel()
        doorbellRingTask = Task { @MainActor [weak self] in
            guard let self else { return }

            defer {
                if self.doorbellRingID == ringID {
                    self.isRingingDoorbell = false
                    self.doorbellRingTask = nil
                    self.doorbellRingID = nil
                }
            }

            do {
                let reply = try await PairingDoorbellClient.ring(host: host, deviceName: deviceName)

                guard !Task.isCancelled else { return }

                self.handleDoorbellReply(reply)
            } catch is CancellationError { return } catch {
                guard !Task.isCancelled else { return }

                self.pairingStatus = String(
                    localized: "Unable to reach \(host.name).",
                    comment: "The argument is the Mac's name.")
                self.pairingFriendlyStatus = FriendlyStatus.make(
                    .unreachable(macName: host.name), raw: String(describing: error))
                NearaLog.pairing.error(
                    "Doorbell: ring failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func acceptPairingCode(_ string: String) -> Bool {
        guard canStartPairing else { return false }

        guard string.hasPrefix(PairingInvitation.prefix) else { return false }

        do {
            let invitation = try PairingInvitation.fromPairingString(string)

            pendingInvitation = invitation
            pairingFriendlyStatus = nil
            pairingStatus = String(localized: "Mac found! Ready to pair.")

            return true

        } catch {
            NearaLog.pairing.warning(
                "Invalid invitation: \(String(describing: error), privacy: .public)")

            let raw = "Invalid pairing invitation: \(error)"
            pairingStatus = String(localized: "Invalid pairing invitation.")
            pairingFriendlyStatus = FriendlyStatus.make(.other(raw: raw), raw: raw)

            return false
        }
    }

    func requestPairing() {
        guard canRequestPairing, pairingAttemptID == nil, let pendingInvitation, let localCard
        else { return }

        let attemptID = UUID()

        pairingAttemptID = attemptID

        startPairingAttemptTimeout(attemptID: attemptID)

        pairingStatus = String(localized: "Waiting for your Mac...")

        do {
            try pairingConnection.connect(
                invitation: pendingInvitation, clientCard: localCard, attemptID: attemptID,

                onResult: { [weak self] result in
                    self?.handlePairingResult(result, attemptID: attemptID)
                })

        } catch {
            abortClientPairing()

            pairingStatus = String(localized: "Unable to request pairing.")

            NearaLog.pairing.error(
                "Unable to start: \(String(describing: error), privacy: .public)")
        }
    }

    func cancelPairing() {
        guard
            pairingAttemptID != nil || pendingInvitation != nil || provisionalRequestID != nil
                || isRingingDoorbell
        else { return }

        abortClientPairing()

        pairingStatus = String(localized: "Pairing cancelled.")
    }

    func abortClientPairing() {
        doorbellRingTask?.cancel()
        doorbellRingTask = nil
        isRingingDoorbell = false
        shouldPresentQRScanner = false
        pendingManualPairingID = nil
        pairingScannerHint = nil

        pairingAttemptID = nil

        pairingAttemptTimer.cancel()
        finalizationTimer.cancel()

        provisionalHost = nil
        provisionalRequestID = nil
        expectedFinalization = nil

        activeAuthenticatedConnectionID = nil
        completedFinalization = nil

        pendingInvitation = nil

        pairingConnection.disconnect()
        connection.disconnect()

        pairingFriendlyStatus = nil
        pairingStatus = String(localized: "Pairing failed.")

        NearaLog.pairing.info("Provisional trust discarded")
    }
}
