//
//  PairingConnection.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation
import Network
import os

enum PairingResponseError: Error { case invalidResponse }

enum PairingConnectionError: Error {
    case alreadyRunning
    case invalidEndpoint
    case invalidClientRole
}

enum PairingConnectionFailure: Error {
    case authenticationTimedOut
    case responseTimedOut
    case invalidALPN
    case connectionFailed(String)
    case requestFailed
    case sendFailed(String)
    case receiveFailed(String)
    case invalidResponse
    case truncatedResponse
    case unexpectedEOF
    case cancelled
}

enum PairingConnectionResult {
    case decision(PairingResponse)
    case failed(PairingConnectionFailure)
}

@MainActor final class PairingConnection {
    // MARK: - Private Types

    private enum Phase: Equatable {
        case idle
        case connecting
        case awaitingResponse
    }

    private struct Attempt {
        let id: UUID
        let request: PairingRequest

        let authenticationDeadline: ContinuousClock.Instant

        let operationDeadline: ContinuousClock.Instant

        let onResult: @MainActor (PairingConnectionResult) -> Void
    }

    // MARK: - Private Properties

    private var phase: Phase = .idle
    private var attempt: Attempt?

    private var connection: NWConnection?
    private var framer = PairingFramer()

    private var authenticationTimeoutTask: Task<Void, Never>?
    private var operationTimeoutTask: Task<Void, Never>?

    // MARK: - Private Methods

    private func isCurrent(_ connection: NWConnection, attemptID: UUID) -> Bool {
        self.connection === connection && phase != .idle
            &&

            PairingLifecyclePolicy.ownsOperation(expectedID: attemptID, activeID: attempt?.id)
    }

    private func handleConnectionState(
        _ state: NWConnection.State, connection: NWConnection, attemptID: UUID
    ) {
        guard isCurrent(connection, attemptID: attemptID), let attempt else { return }

        switch state {
        case .ready:
            guard phase == .connecting else { return }

            guard
                PairingLifecyclePolicy.isBeforeDeadline(
                    now: ContinuousClock().now, deadline: attempt.authenticationDeadline)
            else {
                finish(.failed(.authenticationTimedOut), attemptID: attemptID)

                return
            }

            guard TLSConfiguration.verifyPairingALPN(connection) else {
                finish(.failed(.invalidALPN), attemptID: attemptID)

                return
            }

            do {
                let data = try makeRequest(attempt.request)

                authenticationTimeoutTask?.cancel()
                authenticationTimeoutTask = nil

                phase = .awaitingResponse

                sendRequest(data, connection: connection, attemptID: attemptID)

                receiveResponse(from: connection, attemptID: attemptID)

            } catch { finish(.failed(.requestFailed), attemptID: attemptID) }

        case .failed(let error):
            finish(.failed(.connectionFailed(String(describing: error))), attemptID: attemptID)

        case .cancelled: finish(.failed(.cancelled), attemptID: attemptID)

        case .waiting: NearaLog.pairing.debug("Connection waiting")

        // Existing deadlines remain active.
        // Do not restart either deadline.

        default: break
        }
    }

    private func makeRequest(_ request: PairingRequest) throws -> Data {
        try request.validate()

        let payload = try JSONEncoder().encode(request)

        let message = PairingMessage(type: .request, payload: payload)

        guard let data = message.serialize() else { throw PairingRequestError.payloadTooLarge }

        return data
    }

    private func sendRequest(_ data: Data, connection: NWConnection, attemptID: UUID) {
        connection.send(
            content: data,

            completion: .contentProcessed { [weak self, weak connection] error in

                guard let error else { return }

                let description = String(describing: error)

                DispatchQueue.main.async {
                    guard let self, let connection, self.isCurrent(connection, attemptID: attemptID)
                    else { return }

                    self.finish(.failed(.sendFailed(description)), attemptID: attemptID)
                }
            })
    }

    private func receiveResponse(from connection: NWConnection, attemptID: UUID) {
        connection.receive(
            minimumIncompleteLength: 1, maximumLength: PairingMessage.maxPayloadSize
        ) {
            [weak self, weak connection] data, _, isComplete, error in

            DispatchQueue.main.async {
                guard let self, let connection, self.isCurrent(connection, attemptID: attemptID)
                else { return }

                self.handleResponseData(
                    data, isComplete: isComplete, error: error, connection: connection,
                    attemptID: attemptID)
            }
        }
    }

    private func handleResponseData(
        _ data: Data?, isComplete: Bool, error: NWError?, connection: NWConnection, attemptID: UUID
    ) {
        guard isCurrent(connection, attemptID: attemptID), phase == .awaitingResponse, let attempt
        else { return }

        guard ContinuousClock().now < attempt.operationDeadline else {
            finish(.failed(.responseTimedOut), attemptID: attemptID)

            return
        }

        if let error {
            finish(.failed(.receiveFailed(String(describing: error))), attemptID: attemptID)

            return
        }

        do {
            if let data, !data.isEmpty {
                let messages = try framer.feed(data)

                guard messages.count <= 1 else { throw PairingResponseError.invalidResponse }

                if let message = messages.first {
                    guard framer.isEmpty, message.type == .response else {
                        throw PairingResponseError.invalidResponse
                    }

                    let response = try JSONDecoder().decode(
                        PairingResponse.self, from: message.payload)

                    try validateResponse(response, against: attempt.request)

                    guard ContinuousClock().now < attempt.operationDeadline else {
                        finish(.failed(.responseTimedOut), attemptID: attemptID)

                        return
                    }

                    finish(.decision(response), attemptID: attemptID)

                    return
                }
            }

            if isComplete {
                do {
                    try framer.finish()

                    finish(.failed(.unexpectedEOF), attemptID: attemptID)

                } catch { finish(.failed(.truncatedResponse), attemptID: attemptID) }

                return
            }

            receiveResponse(from: connection, attemptID: attemptID)

        } catch { finish(.failed(.invalidResponse), attemptID: attemptID) }
    }

    private func validateResponse(_ response: PairingResponse, against request: PairingRequest)
        throws
    {
        guard response.version == 1,

            response.invitationID == request.invitationID,

            response.requestID == request.requestID,

            response.clientFingerprint.count == 32,

            response.clientFingerprint == request.clientCard.certificateFingerprint
        else { throw PairingResponseError.invalidResponse }
    }

    private func startTimeouts(for attempt: Attempt) {
        let attemptID = attempt.id
        let authenticationDeadline = attempt.authenticationDeadline

        let operationDeadline = attempt.operationDeadline

        let clock = ContinuousClock()

        authenticationTimeoutTask = Task { @MainActor [weak self] in

            do { try await clock.sleep(until: authenticationDeadline) } catch { return }

            guard let self, !Task.isCancelled,

                PairingLifecyclePolicy.shouldExpire(
                    now: clock.now,

                    scheduledDeadline: authenticationDeadline,

                    activeDeadline: self.attempt?.authenticationDeadline,

                    expectedOperationID: attemptID,

                    activeOperationID: self.attempt?.id,

                    phaseMatches: self.phase == .connecting)
            else { return }

            self.finish(.failed(.authenticationTimedOut), attemptID: attemptID)
        }

        operationTimeoutTask = Task { @MainActor [weak self] in

            do { try await clock.sleep(until: operationDeadline) } catch { return }

            guard let self, !Task.isCancelled,

                PairingLifecyclePolicy.shouldExpire(
                    now: clock.now,

                    scheduledDeadline: operationDeadline,

                    activeDeadline: self.attempt?.operationDeadline,

                    expectedOperationID: attemptID,

                    activeOperationID: self.attempt?.id,

                    phaseMatches: self.phase != .idle)
            else { return }

            self.finish(.failed(.responseTimedOut), attemptID: attemptID)
        }
    }

    private func finish(_ result: PairingConnectionResult, attemptID: UUID) {
        guard let attempt, phase != .idle,

            PairingLifecyclePolicy.ownsOperation(expectedID: attemptID, activeID: attempt.id)
        else { return }

        let callback = attempt.onResult

        clearAttempt()

        callback(result)
    }

    private func clearAttempt() {
        let oldConnection = connection

        connection = nil
        attempt = nil
        phase = .idle

        authenticationTimeoutTask?.cancel()
        authenticationTimeoutTask = nil

        operationTimeoutTask?.cancel()
        operationTimeoutTask = nil

        framer = PairingFramer()

        oldConnection?.stateUpdateHandler = nil
        oldConnection?.cancel()
    }

    // MARK: - Methods

    func connect(
        invitation: PairingInvitation, clientCard: PairingCard, attemptID: UUID,
        onResult: @escaping @MainActor (PairingConnectionResult) -> Void
    ) throws {
        guard phase == .idle, connection == nil, attempt == nil else {
            throw PairingConnectionError.alreadyRunning
        }

        try invitation.validate()
        try clientCard.validate()

        guard clientCard.role == .client else { throw PairingConnectionError.invalidClientRole }

        guard let host = invitation.hostCard.host, invitation.pairingPort != 0,
            let port = NWEndpoint.Port(rawValue: invitation.pairingPort)
        else { throw PairingConnectionError.invalidEndpoint }

        let request = PairingRequest(
            version: 1, invitationID: invitation.invitationID, requestID: UUID(),
            secret: invitation.secret, clientCard: clientCard)

        try request.validate()

        let parameters = TLSConfiguration.pairingClientParameters(
            expectedHostFingerprint: invitation.hostCard.certificateFingerprint)

        let connection = NWConnection(
            host: NWEndpoint.Host(DebugHostOverride.resolve(host)), port: port, using: parameters)

        let clock = ContinuousClock()
        let now = clock.now

        let attempt = Attempt(
            id: attemptID, request: request,

            authenticationDeadline: now.advanced(by: .seconds(10)),

            operationDeadline: now.advanced(by: .seconds(70)),

            onResult: onResult)

        self.attempt = attempt
        self.connection = connection

        phase = .connecting
        framer = PairingFramer()

        connection.stateUpdateHandler = { [weak self, weak connection] state in

            DispatchQueue.main.async {
                guard let self, let connection, self.isCurrent(connection, attemptID: attemptID)
                else { return }

                self.handleConnectionState(state, connection: connection, attemptID: attemptID)
            }
        }

        startTimeouts(for: attempt)

        connection.start(queue: .main)
    }

    /// Owner-initiated cancellation.
    /// Does not deliver a terminal result.
    func disconnect() { clearAttempt() }
}
