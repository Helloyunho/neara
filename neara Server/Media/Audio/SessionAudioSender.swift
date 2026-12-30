//
//  SessionAudioSender.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation
import os

nonisolated final class SessionAudioSender: @unchecked Sendable {
    // MARK: - Private Properties

    private let scope: SessionWorkScope
    private let grant: SessionGrant

    private let sendSessionData: (Data, SessionContext, VideoSubmissionBudget.Ticket?) -> Void

    private let budget = VideoSubmissionBudget(limit: 16)

    private let lock = NSLock()
    private let onFailure: (String) -> Void

    private var closed = false

    private var pendingConfiguration: StreamMessage?
    private var configurationSent = false

    private var droppedPackets: UInt64 = 0
    private var nextSequenceNumber: UInt32 = 0

    // MARK: - Private Methods

    // Caller holds lock.
    private func countDrop() {
        droppedPackets &+= 1

        if droppedPackets % 50 == 0 {
            NearaLog.audio.warning("Dropped packets: \(self.droppedPackets, privacy: .public)")
        }
    }

    // Caller holds lock. Returns failure reason on error.
    private func submit(_ message: StreamMessage, ticket: VideoSubmissionBudget.Ticket) -> String? {
        let outgoing = StreamMessage(
            type: message.type, flags: message.flags, sequenceNumber: nextSequenceNumber,
            timestamp: message.timestamp, payload: message.payload)

        nextSequenceNumber &+= 1

        do {
            let authorized = try SessionMessageGate.wrapOutgoing(
                outgoing, localRole: .host, connectionID: scope.context.connectionID,
                authorizedConnectionID: scope.context.connectionID, grant: grant)

            sendSessionData(authorized.serialize(), scope.context, ticket)

            return nil

        } catch {
            ticket.finish()

            return "Audio authorization failed: \(error)"
        }
    }

    // MARK: - Initialization

    init(
        scope: SessionWorkScope, grant: SessionGrant,
        sendSessionData: @escaping (Data, SessionContext, VideoSubmissionBudget.Ticket?) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        self.scope = scope
        self.grant = grant
        self.sendSessionData = sendSessionData
        self.onFailure = onFailure
    }

    convenience init(
        scope: SessionWorkScope, grant: SessionGrant, server: NearaServer,
        onFailure: @escaping (String) -> Void
    ) {
        self.init(
            scope: scope, grant: grant,
            sendSessionData: { data, context, ticket in
                server.sendSessionData(data, context: context, ticket: ticket)
            }, onFailure: onFailure)
    }

    // MARK: - Methods

    func send(_ message: StreamMessage) {
        var failureReason: String?

        lock.lock()

        if !closed && scope.isActive {
            switch message.type {
            case .audioConfiguration:
                pendingConfiguration = message
                configurationSent = false

                if let ticket = budget.acquire() {
                    if let error = submit(message, ticket: ticket) {
                        failureReason = error
                    } else {
                        pendingConfiguration = nil
                        configurationSent = true
                        NearaLog.audio.info("Configuration sent")
                    }
                }

            case .audioFrame:
                if let pending = pendingConfiguration {
                    guard let configTicket = budget.acquire() else {
                        countDrop()
                        break
                    }

                    if let error = submit(pending, ticket: configTicket) {
                        failureReason = error
                        break
                    }

                    pendingConfiguration = nil
                    configurationSent = true
                    NearaLog.audio.info("Configuration sent")
                }

                guard configurationSent else {
                    countDrop()
                    break
                }

                guard let ticket = budget.acquire() else {
                    countDrop()
                    break
                }

                if let error = submit(message, ticket: ticket) { failureReason = error }

            default: failureReason = "Invalid audio message type"
            }
        }

        if failureReason != nil {
            closed = true
            budget.close()
            pendingConfiguration = nil
            configurationSent = false
        }

        lock.unlock()

        if let failureReason { onFailure(failureReason) }
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }

        closed = true
        budget.close()
        pendingConfiguration = nil
        configurationSent = false
    }
}
