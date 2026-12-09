//
//  PairingServer+Receiving.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Network
import Security
import os

extension PairingServer {
    // MARK: - Private Methods

    private func handleConnectionState(_ state: NWConnection.State, connection: NWConnection) {
        switch state {
        case .ready:
            guard phase == .receivingRequest, !receiveStarted else { return }
            guard deadlineIsValid else {
                rejectConnection()
                return
            }

            guard let configuration,
                invitationManager.isActive(invitationID: configuration.invitationID)
            else {
                finish(reason: .invitationExpired)
                return
            }

            guard TLSConfiguration.verifyPairingALPN(connection) else {
                rejectConnection()
                return
            }

            receiveStarted = true

            NearaLog.pairing.info("TLS connection ready")

            receive(from: connection)

        case .failed(let error):
            switch phase {
            case .receivingRequest: rejectConnection()
            case .responding: finish(reason: .responseFailed(String(describing: error)))
            default: finish(reason: .receiveFailed(String(describing: error)))
            }

        case .cancelled: handlePeerClosure()
        case .waiting: NearaLog.pairing.debug("Connection waiting")
        default: break
        }
    }

    private func receive(from connection: NWConnection) {
        guard let configuration, let connectionID else { return }

        let operationID = configuration.operationID

        connection.receive(
            minimumIncompleteLength: 1, maximumLength: PairingMessage.maxPayloadSize
        ) {
            [weak self, weak connection] data, _, isComplete, error in
            DispatchQueue.main.async {
                guard let self, let connection,
                    self.isCurrent(connection, operationID: operationID, connectionID: connectionID)
                else { return }

                self.handleReceivedData(
                    data, isComplete: isComplete, error: error, connection: connection)
            }
        }
    }

    private func handleReceivedData(
        _ data: Data?, isComplete: Bool, error: NWError?, connection: NWConnection
    ) {
        guard self.connection === connection else { return }
        guard deadlineIsValid else {
            handleDeadlineExpiry()
            return
        }

        if let error {
            if phase == .receivingRequest {
                rejectConnection()
            } else {
                finish(reason: .receiveFailed(String(describing: error)))
            }
            return
        }

        switch phase {
        case .receivingRequest:
            receiveRequestData(data, isComplete: isComplete, connection: connection)

        case .awaitingApproval, .responding:
            guard data?.isEmpty ?? true else {
                finish(reason: .unexpectedData)
                return
            }

            if isComplete {
                handlePeerClosure()
                return
            }

            receive(from: connection)

        case .idle, .listening: finish(reason: .unexpectedData)
        }
    }

    private func receiveRequestData(_ data: Data?, isComplete: Bool, connection: NWConnection) {
        do {
            if let data, !data.isEmpty {
                let messages = try framer.feed(data)
                guard messages.count <= 1 else { throw PairingServerError.unexpectedMessage }
                if let message = messages.first {
                    guard framer.isEmpty, !isComplete else {
                        throw PairingServerError.unexpectedMessage
                    }

                    try acceptRequest(message)

                    if self.connection === connection { receive(from: connection) }
                    return
                }
            }

            if isComplete {
                do {
                    try framer.finish()
                    NearaLog.pairing.warning("EOF without request")
                } catch { NearaLog.pairing.warning("Truncated request") }

                rejectConnection()
                return
            }

            receive(from: connection)

        } catch {
            NearaLog.pairing.warning("Request rejected")
            rejectConnection()
        }
    }

    private func acceptRequest(_ message: PairingMessage) throws {
        guard phase == .receivingRequest, pendingRequest == nil, message.type == .request,
            let configuration, deadlineIsValid
        else { throw PairingServerError.unexpectedMessage }

        let request = try JSONDecoder().decode(PairingRequest.self, from: message.payload)
        try request.validate()

        guard deadlineIsValid,
            request.invitationID == configuration.invitationID,
            invitationManager.isActive(invitationID: configuration.invitationID),
            invitationManager.consume(invitationID: request.invitationID, secret: request.secret)
        else { throw PairingServerError.invalidInvitation }

        let pending = PendingPairingRequest(request: request)
        pendingRequest = pending

        closeListener()

        expirationTask?.cancel()
        expirationTask = nil

        phase = .awaitingApproval

        startTimeout(duration: .seconds(60), expectedPhase: .awaitingApproval)

        configuration.onEvent(.pendingRequest(pending))
    }

    private func handlePeerClosure() {
        switch phase {
        case .receivingRequest: rejectConnection()

        case .responding:
            guard deadlineIsValid else {
                finish(reason: .responseTimedOut)
                return
            }

            if let submittedDecision {
                finish(reason: .responseSubmitted(submittedDecision))
            } else {
                finish(reason: .peerDisconnected)
            }

        default: finish(reason: .peerDisconnected)
        }
    }

    // MARK: - Methods

    func accept(_ connection: NWConnection) {
        guard let configuration, phase == .listening, self.connection == nil, pendingRequest == nil
        else {
            connection.cancel()
            return
        }

        guard invitationManager.isActive(invitationID: configuration.invitationID) else {
            connection.cancel()
            finish(reason: .invitationExpired)
            return
        }

        let operationID = configuration.operationID
        let connectionID = UUID()

        self.connection = connection
        self.connectionID = connectionID

        framer = PairingFramer()
        receiveStarted = false

        phase = .receivingRequest

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            DispatchQueue.main.async {
                guard let self, let connection,
                    self.isCurrent(connection, operationID: operationID, connectionID: connectionID)
                else { return }

                self.handleConnectionState(state, connection: connection)
            }
        }

        startTimeout(duration: .seconds(10), expectedPhase: .receivingRequest)

        connection.start(queue: .main)
    }

    func isCurrent(_ connection: NWConnection, operationID: UUID, connectionID: UUID) -> Bool {
        guard self.connection === connection else { return false }

        return PairingLifecyclePolicy.ownsConnection(
            expectedOperationID: operationID, activeOperationID: configuration?.operationID,
            expectedConnectionID: connectionID, activeConnectionID: self.connectionID)
    }

    func rejectConnection() {
        clearConnection()

        guard let configuration else { return }

        guard invitationManager.isActive(invitationID: configuration.invitationID) else {
            finish(reason: .invitationExpired)
            return
        }

        failedAttempts += 1

        NearaLog.pairing.warning(
            "Failed attempt: \(self.failedAttempts, privacy: .public) / \(self.maxFailedAttempts, privacy: .public)"
        )

        if PairingLifecyclePolicy.attemptLimitReached(
            failedAttempts: failedAttempts, maximum: maxFailedAttempts)
        {
            finish(reason: .attemptLimitReached)
            return
        }

        phase = .listening
    }
}
