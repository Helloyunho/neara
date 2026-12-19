//
//  ClientController+Unlock.swift
//  neara Client
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import os

extension ClientController {
    // MARK: - Types

    enum MacUnlockPhase: Equatable {
        case idle
        case requesting
        case authenticating
        case waitingForMac
    }

    // MARK: - Private Methods

    private func finishMacUnlock(message: String?) {
        macUnlockTimer.cancel()
        pendingMacUnlockRequestID = nil
        macUnlockPhase = .idle
        macUnlockMessage = message
    }

    private func armMacUnlockTimeout(requestID: UUID, seconds: Int) {
        macUnlockTimer.arm(duration: .seconds(seconds)) { [weak self] in
            guard let self, self.pendingMacUnlockRequestID == requestID else { return }

            self.finishMacUnlock(
                message: String(
                    localized: "Your Mac didn't answer. Try again.",
                    comment: "Shown when the Mac does not respond to an unlock request."))
        }
    }

    private func message(for outcome: MacUnlockOutcome) -> String? {
        switch outcome {
        case .unlocked: return nil

        case .notAllowed:
            return String(
                localized: "Unlocking isn't turned on for this device in your Mac's settings.",
                comment: "Mac unlock refusal.")

        case .notLocked:
            return String(
                localized: "Your Mac is already unlocked.", comment: "Mac unlock refusal.")

        case .expired:
            return String(
                localized: "That took too long. Try again.", comment: "Mac unlock refusal.")

        case .invalidProof:
            return String(
                localized:
                    "Your Mac didn't accept this device's unlock key. Reset it in your Mac's Devices settings.",
                comment: "Mac unlock refusal.")

        case .rateLimited:
            return String(
                localized: "Too many attempts. Wait a minute and try again.",
                comment: "Mac unlock refusal.")

        case .typingFailed:
            return String(
                localized: "Your Mac stayed locked. Check that the saved password is still right.",
                comment: "Mac unlock refusal.")
        }
    }

    private func message(for error: MacUnlockKeyStore.KeyError) -> String? {
        switch error {
        case .cancelled: return nil

        case .secureEnclaveUnavailable, .biometryUnavailable:
            return String(
                localized: "Face ID or Touch ID isn't available on this device.",
                comment: "Mac unlock error.")

        case .keyMissing, .keyInvalidated:
            return String(
                localized:
                    "This device's unlock key no longer works. Reset it in your Mac's Devices settings.",
                comment: "Mac unlock error. Shown after Face ID or Touch ID data changed.")

        case .failed:
            return String(
                localized: "Couldn't set up unlocking on this device.", comment: "Mac unlock error.")
        }
    }

    // MARK: - Methods

    /// The unlock button appears only when it can work right now.
    var canOfferMacUnlock: Bool {
        guard activeCapabilities.contains(.macUnlock), let status = macUnlockStatus else {
            return false
        }

        return status.isLocked && status.isAvailable
    }

    func resetMacUnlock() {
        macUnlockStatus = nil
        finishMacUnlock(message: nil)
    }

    /// Drops unlock state when the session no longer holds the permission.
    func reconcileMacUnlock(for capabilities: SessionCapabilities) {
        if !capabilities.contains(.macUnlock) { resetMacUnlock() }
    }

    func acceptMacUnlockStatus(_ payload: Data) throws {
        let status = try MacUnlockStatus.deserialize(payload)

        macUnlockStatus = status

        if !status.isLocked, macUnlockPhase == .idle { macUnlockMessage = nil }
    }

    func requestMacUnlock() {
        guard macUnlockPhase == .idle, canOfferMacUnlock,
            case .authorized(let connectionID, let grant) = clientSessionState,
            activeAuthenticatedConnectionID == connectionID
        else { return }

        do {
            let request = MacUnlockChallengeRequest(requestID: UUID())
            let message = StreamMessage.control(
                .macUnlockChallengeRequest, payload: try request.serialize())

            try sendSessionMessage(message, connectionID: connectionID, sessionID: grant.sessionID)

            pendingMacUnlockRequestID = request.requestID
            macUnlockPhase = .requesting
            macUnlockMessage = nil

            armMacUnlockTimeout(requestID: request.requestID, seconds: 15)
        } catch {
            finishMacUnlock(
                message: String(
                    localized: "Couldn't reach your Mac. Try again.",
                    comment: "Shown when an unlock request could not be sent."))
        }
    }

    func acceptMacUnlockChallenge(_ payload: Data) throws {
        let challenge = try MacUnlockChallenge.deserialize(payload)

        guard case .authorized(let connectionID, let grant) = clientSessionState,
            activeAuthenticatedConnectionID == connectionID,
            pendingMacUnlockRequestID == challenge.requestID, macUnlockPhase == .requesting,
            let hostFingerprint = activePeerFingerprint,
            let clientFingerprint = localCard?.certificateFingerprint,
            let status = macUnlockStatus
        else { throw SessionAuthorizationError.invalidState }

        macUnlockTimer.cancel()
        macUnlockPhase = .authenticating

        let signedPayload = MacUnlockSignature.signedPayload(
            sessionID: grant.sessionID, clientFingerprint: clientFingerprint,
            hostFingerprint: hostFingerprint, nonce: challenge.nonce)
        let isEnrolled = status.isEnrolled
        let reason = String(
            localized: "Unlock your Mac",
            comment: "Face ID / Touch ID prompt shown before unlocking the Mac.")

        // Signing waits on Face ID, so it must not block the main actor.
        Task { @MainActor [weak self] in
            let result = await Task.detached {
                Result {
                    try MacUnlockKeyStore.prove(
                        payload: signedPayload, macFingerprint: hostFingerprint,
                        isEnrolledOnMac: isEnrolled, reason: reason)
                }
            }.value

            self?.sendMacUnlockProof(
                result, challenge: challenge, connectionID: connectionID, sessionID: grant.sessionID)
        }
    }

    private func sendMacUnlockProof(
        _ result: Result<MacUnlockKeyStore.Proof, Error>, challenge: MacUnlockChallenge,
        connectionID: UUID, sessionID: UUID
    ) {
        guard pendingMacUnlockRequestID == challenge.requestID,
            macUnlockPhase == .authenticating
        else { return }

        switch result {
        case .failure(let error):
            let keyError = error as? MacUnlockKeyStore.KeyError ?? .failed

            finishMacUnlock(message: message(for: keyError))

        case .success(let proof):
            do {
                let payload = try MacUnlockProof(
                    requestID: challenge.requestID, nonce: challenge.nonce,
                    signature: proof.signature, enrollmentPublicKey: proof.enrollmentPublicKey
                ).serialize()

                try sendSessionMessage(
                    StreamMessage.control(.macUnlockProof, payload: payload),
                    connectionID: connectionID, sessionID: sessionID)

                macUnlockPhase = .waitingForMac
                armMacUnlockTimeout(requestID: challenge.requestID, seconds: 20)
            } catch {
                finishMacUnlock(
                    message: String(
                        localized: "Couldn't reach your Mac. Try again.",
                        comment: "Shown when an unlock request could not be sent."))
            }
        }
    }

    func acceptMacUnlockResult(_ payload: Data) throws {
        let result = try MacUnlockResult.deserialize(payload)

        guard result.requestID == pendingMacUnlockRequestID else {
            throw SessionAuthorizationError.requestMismatch
        }

        // A refusal can arrive instead of a challenge, so any phase may end here.
        finishMacUnlock(message: message(for: result.outcome))

        NearaLog.session.info("Mac unlock result: \(result.outcome.rawValue, privacy: .public)")
    }
}
