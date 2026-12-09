//
//  SessionTouchSender.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation
import os

@MainActor final class SessionTouchSender {
    // MARK: - Private Properties

    private let connection: NearaConnection
    private let grant: SessionGrant

    private let budget = VideoSubmissionBudget(limit: 256)

    private let onFailure: (String) -> Void
    private let clock = ContinuousClock()
    private let startedAt: ContinuousClock.Instant

    private var sequenceNumber: UInt32 = 0
    private var closed = false
    private var hadActiveContacts = false
    private var hadActiveStylusTip = false
    private var hadActiveMouseButtons = false

    // MARK: - Private Methods

    @discardableResult private func sendAuthorizedInput(
        type: MessageType, payload: Data, failurePrefix: String
    ) -> Bool { sendAuthorizedBatch(type: type, payloads: [payload], failurePrefix: failurePrefix) }

    @discardableResult private func sendAuthorizedBatch(
        type: MessageType, payloads: [Data], failurePrefix: String
    ) -> Bool {
        guard !payloads.isEmpty else { return true }

        guard let ticket = budget.acquire() else {
            NearaLog.input.debug("Input submission budget full; dropping snapshot")
            return false
        }

        let elapsed = startedAt.duration(to: clock.now)

        let components = elapsed.components

        let timestamp =
            UInt64(max(0, components.seconds)) * 1_000_000 + UInt64(max(0, components.attoseconds))
            / 1_000_000_000_000

        do {
            var combined = Data()
            combined.reserveCapacity(payloads.count * 32)

            for payload in payloads {
                let message = StreamMessage(
                    type: type, flags: [], sequenceNumber: sequenceNumber, timestamp: timestamp,
                    payload: payload)

                sequenceNumber &+= 1

                let authorized = try SessionMessageGate.wrapOutgoing(
                    message, localRole: .client, connectionID: context.connectionID,
                    authorizedConnectionID: context.connectionID, grant: grant)

                combined.append(authorized.serialize())
            }

            connection.sendSessionData(combined, context: context, ticket: ticket)

            return true

        } catch {
            ticket.finish()

            fail("\(failurePrefix): \(error)")
            return false
        }
    }

    private func serializePayloads<T>(
        _ inputs: [T], failureMessage: String, serialize: (T) -> Data?
    ) -> [Data]? {
        var payloads: [Data] = []
        payloads.reserveCapacity(inputs.count)
        for input in inputs {
            guard let payload = serialize(input) else {
                fail(failureMessage)
                return nil
            }
            payloads.append(payload)
        }
        return payloads
    }

    private func fail(_ reason: String) {
        guard !closed else { return }

        close()

        onFailure(reason)
    }

    // MARK: - Properties

    let scope: SessionWorkScope

    var onAllContactsEnded: (() -> Void)?

    var context: SessionContext { scope.context }

    var isActive: Bool { !closed && scope.isActive }

    // MARK: - Initialization

    init(
        scope: SessionWorkScope, connection: NearaConnection, grant: SessionGrant,
        onFailure: @escaping (String) -> Void
    ) {
        self.scope = scope
        self.connection = connection
        self.grant = grant
        self.onFailure = onFailure
        self.startedAt = ContinuousClock().now
    }

    // MARK: - Methods

    func send(_ contacts: [NormalizedTouchContact]) {
        guard isActive else { return }

        let input = TouchInput(contacts: contacts)

        guard let payload = input.serialize() else {
            fail("Invalid local touch snapshot")
            return
        }

        guard
            sendAuthorizedInput(
                type: .touchInput, payload: payload, failurePrefix: "Touch authorization failed")
        else { return }

        let hasActiveContacts = contacts.contains(where: \.isTouching)
        let allContactsEnded = hadActiveContacts && !hasActiveContacts
        hadActiveContacts = hasActiveContacts

        if allContactsEnded { onAllContactsEnded?() }
    }

    func sendStylus(_ input: StylusInput) { sendStylusBatch([input]) }

    func sendStylusBatch(_ inputs: [StylusInput]) {
        guard isActive, !inputs.isEmpty,
            let payloads = serializePayloads(
                inputs, failureMessage: "Invalid local stylus snapshot",
                serialize: { $0.serialize() }),
            sendAuthorizedBatch(
                type: .stylusInput, payloads: payloads, failurePrefix: "Stylus authorization failed"
            )
        else { return }

        var stylusStrokeEnded = false
        for input in inputs {
            let isTipDown = input.flags.contains(.tip)
            if hadActiveStylusTip && !isTipDown { stylusStrokeEnded = true }
            hadActiveStylusTip = isTipDown
        }

        if stylusStrokeEnded { onAllContactsEnded?() }
    }

    func sendMouse(_ input: MouseInput) { sendMouseBatch([input]) }

    func sendMouseBatch(_ inputs: [MouseInput]) {
        guard isActive, !inputs.isEmpty,
            let payloads = serializePayloads(
                inputs, failureMessage: "Invalid local mouse snapshot",
                serialize: { $0.serialize() }),
            sendAuthorizedBatch(
                type: .mouseInput, payloads: payloads, failurePrefix: "Mouse authorization failed")
        else { return }

        var mousePressEnded = false
        for input in inputs {
            let hasButtons = !input.flags.intersection(.allButtons).isEmpty
            if hadActiveMouseButtons && !hasButtons { mousePressEnded = true }
            hadActiveMouseButtons = hasButtons
        }

        if mousePressEnded { onAllContactsEnded?() }
    }

    func close() {
        guard !closed else { return }

        closed = true
        hadActiveContacts = false
        hadActiveStylusTip = false
        hadActiveMouseButtons = false
        budget.close()
    }
}
