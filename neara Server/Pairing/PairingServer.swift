//
//  PairingServer.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation
import Network
import Security
import os

enum PairingServerError: Error {
    case alreadyRunning
    case unexpectedMessage
    case invalidInvitation
    case responseEncodingFailed
    case invalidState
}

enum PairingServerPhase: Equatable {
    case idle
    case listening
    case receivingRequest
    case awaitingApproval
    case responding
}

@MainActor final class PairingServer {

    // MARK: - Private Properties

    private let clock = ContinuousClock()

    private var listener: NWListener?
    var connection: NWConnection?

    private var connectionDeadline: ContinuousClock.Instant?
    private var timeoutTask: Task<Void, Never>?
    var expirationTask: Task<Void, Never>?
    var failedAttempts = 0

    // MARK: - Private Methods

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready: NearaLog.pairing.info("Listener ready")

        case .failed(let error): finish(reason: .listenerFailed(String(describing: error)))

        case .cancelled: finish(reason: .cancelled)

        default: break
        }
    }

    private func startExpirationTask(configuration: PairingServerConfiguration) {
        expirationTask?.cancel()

        guard let remaining = invitationManager.remainingLifetime else { return }
        let deadline = clock.now.advanced(by: remaining)
        let operationID = configuration.operationID
        let invitationID = configuration.invitationID
        let clock = self.clock

        expirationTask = Task { @MainActor [weak self] in
            do { try await clock.sleep(until: deadline) } catch { return }

            guard let self, !Task.isCancelled,
                self.configuration?.operationID == operationID,
                self.configuration?.invitationID == invitationID,
                self.phase == .listening || self.phase == .receivingRequest
            else { return }

            self.finish(reason: .invitationExpired)
        }
    }

    private func clearTimeout() {
        timeoutTask?.cancel()
        timeoutTask = nil

        connectionDeadline = nil
    }

    private func clearOperation() {
        let invitationID = configuration?.invitationID

        // Invalidate ownership before cancellation.
        configuration = nil
        phase = .idle

        pendingRequest = nil
        submittedDecision = nil

        expirationTask?.cancel()
        expirationTask = nil

        closeListener()
        clearConnection()

        failedAttempts = 0

        if let invitationID { invitationManager.invalidate(invitationID: invitationID) }
    }

    // MARK: - Properties

    let invitationManager: PairingInvitationManager
    let maxFailedAttempts = 5

    var configuration: PairingServerConfiguration?
    var connectionID: UUID?
    var framer = PairingFramer()

    var receiveStarted = false
    var submittedDecision: PairingDecision?

    var deadlineIsValid: Bool {
        PairingLifecyclePolicy.isBeforeDeadline(now: clock.now, deadline: connectionDeadline)
    }

    var pendingRequest: PendingPairingRequest?
    var phase: PairingServerPhase = .idle

    var isRunning: Bool { configuration != nil }

    // MARK: - Initialization

    init(invitationManager: PairingInvitationManager) { self.invitationManager = invitationManager }

    // MARK: - Methods

    func closeListener() {
        let oldListener = listener

        listener = nil

        oldListener?.stateUpdateHandler = nil
        oldListener?.newConnectionHandler = nil
        oldListener?.cancel()
    }

    func startTimeout(duration: Duration, expectedPhase: PairingServerPhase) {
        clearTimeout()

        guard let configuration, let connectionID else { return }
        let operationID = configuration.operationID
        let deadline = clock.now.advanced(by: duration)

        connectionDeadline = deadline

        let clock = self.clock
        timeoutTask = Task { @MainActor [weak self] in
            do { try await clock.sleep(until: deadline) } catch { return }
            guard let self, !Task.isCancelled,
                self.connectionID == connectionID,
                PairingLifecyclePolicy.shouldExpire(
                    now: clock.now,
                    scheduledDeadline: deadline, activeDeadline: self.connectionDeadline,
                    expectedOperationID: operationID,
                    activeOperationID: self.configuration?.operationID,
                    phaseMatches: self.phase == expectedPhase)
            else { return }

            self.handleDeadlineExpiry()
        }
    }

    func handleDeadlineExpiry() {
        switch phase {
        case .receivingRequest: rejectConnection()

        case .awaitingApproval: finish(reason: .approvalTimedOut)

        case .responding: finish(reason: .responseTimedOut)

        default: break
        }
    }

    func clearConnection() {
        let oldConnection = connection

        connection = nil
        connectionID = nil

        clearTimeout()

        receiveStarted = false
        framer = PairingFramer()

        oldConnection?.stateUpdateHandler = nil
        oldConnection?.cancel()
    }

    func finish(reason: PairingServerStopReason) {
        guard let configuration else { return }
        let requestID = pendingRequest?.requestID

        clearOperation()

        configuration.onEvent(.stopped(requestID: requestID, reason: reason))
    }

    func start(identity: SecIdentity, configuration: PairingServerConfiguration) throws {
        guard phase == .idle, self.configuration == nil, listener == nil, connection == nil else {
            throw PairingServerError.alreadyRunning
        }

        guard invitationManager.isActive(invitationID: configuration.invitationID),
            let invitation = invitationManager.activeInvitation,
            invitation.pairingPort != 0,
            let port = NWEndpoint.Port(rawValue: invitation.pairingPort)
        else { throw PairingServerError.invalidInvitation }

        let parameters = try TLSConfiguration.pairingServerParameters(identity: identity)
        let listener = try NWListener(using: parameters, on: port)
        let operationID = configuration.operationID

        self.configuration = configuration
        self.listener = listener

        phase = .listening
        failedAttempts = 0

        listener.stateUpdateHandler = { [weak self, weak listener] state in
            DispatchQueue.main.async {
                guard let self, let listener, self.listener === listener,
                    self.configuration?.operationID == operationID
                else { return }

                self.handleListenerState(state)
            }
        }

        listener.newConnectionHandler = { [weak self, weak listener] connection in
            DispatchQueue.main.async {
                guard let self, let listener, self.listener === listener,
                    self.configuration?.operationID == operationID
                else {
                    connection.cancel()
                    return
                }

                self.accept(connection)
            }
        }

        startExpirationTask(configuration: configuration)

        listener.start(queue: .main)
    }

    func respond(to requestID: UUID, decision: PairingDecision) throws {
        guard let configuration, let connection, let connectionID, let request = pendingRequest,
            request.requestID == requestID,
            phase == .awaitingApproval
        else { throw PairingServerError.invalidState }

        guard deadlineIsValid else {
            finish(reason: .approvalTimedOut)

            throw PairingServerError.invalidState
        }

        let response = PairingResponse(
            version: 1, invitationID: request.invitationID, requestID: request.requestID,
            clientFingerprint: request.clientCard.certificateFingerprint,
            decision: decision)

        let payload: Data
        do {
            payload = try JSONEncoder().encode(response)
        } catch {
            finish(reason: .responseFailed("Response encoding failed"))

            throw error
        }

        let message = PairingMessage(type: .response, payload: payload)
        guard let data = message.serialize() else {
            finish(reason: .responseFailed("Response serialization failed"))

            throw PairingServerError.responseEncodingFailed
        }
        guard deadlineIsValid else {
            finish(reason: .approvalTimedOut)

            throw PairingServerError.invalidState
        }

        phase = .responding
        submittedDecision = decision

        startTimeout(duration: .seconds(5), expectedPhase: .responding)

        let operationID = configuration.operationID

        connection.send(
            content: data,
            completion: .contentProcessed { [weak self, weak connection] error in
                DispatchQueue.main.async {
                    guard let self, let connection,
                        self.isCurrent(
                            connection, operationID: operationID, connectionID: connectionID),
                        self.phase == .responding,
                        self.pendingRequest?.requestID == requestID
                    else { return }

                    guard self.deadlineIsValid else {
                        self.finish(reason: .responseTimedOut)

                        return
                    }

                    if let error {
                        self.finish(reason: .responseFailed(String(describing: error)))

                        return
                    }

                    NearaLog.pairing.info("Response processed")
                    // Keep the connection open until
                    // the client closes it or timeout.
                }
            })
    }

    func stop() { clearOperation() }
}
