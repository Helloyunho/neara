//
//  SessionGamepadSender.swift
//  neara Client
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation

/// Sends the iPad's game controller state to the Mac while the session
/// holds `.gamepad`.
///
/// Controllers report changes far faster than the Mac needs them, so each
/// slot keeps only its newest snapshot and at most one batch goes out per
/// `minimumInterval`.
@MainActor final class SessionGamepadSender {
    // MARK: - Private Properties

    private static let minimumInterval: Duration = .milliseconds(8)

    private let connection: NearaConnection
    private let grant: SessionGrant
    private let monitor: GameControllerMonitor

    private let budget = VideoSubmissionBudget(limit: 32)
    private let onFailure: (String) -> Void
    private let clock = ContinuousClock()
    private let startedAt: ContinuousClock.Instant

    private var sequenceNumber: UInt32 = 0
    private var closed = false
    private var latest: [GamepadInput?] = Array(repeating: nil, count: GamepadInput.maximumSlots)
    private var lastFlush: ContinuousClock.Instant?
    private var flushTask: Task<Void, Never>?

    // MARK: - Private Methods

    private func submit(_ input: GamepadInput) {
        guard isActive, Int(input.slot) < latest.count else { return }

        latest[Int(input.slot)] = input

        guard flushTask == nil else { return }

        let wait =
            lastFlush.map { Self.minimumInterval - $0.duration(to: clock.now) } ?? .zero

        guard wait > .zero else {
            flush()
            return
        }

        flushTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: wait) } catch { return }

            self?.flushTask = nil
            self?.flush()
        }
    }

    private func flush() {
        guard isActive else { return }

        lastFlush = clock.now

        for slot in latest.indices {
            guard let input = latest[slot] else { continue }

            latest[slot] = nil
            transmit(input)
        }
    }

    private func transmit(_ input: GamepadInput) {
        guard isActive else { return }

        guard let payload = input.serialize() else {
            fail("Invalid gamepad snapshot")
            return
        }

        guard let ticket = budget.acquire() else {
            fail("Gamepad submission budget exhausted")
            return
        }

        let components = startedAt.duration(to: clock.now).components
        let timestamp =
            UInt64(max(0, components.seconds)) * 1_000_000 + UInt64(max(0, components.attoseconds))
            / 1_000_000_000_000

        let message = StreamMessage(
            type: .gamepadInput, flags: [], sequenceNumber: sequenceNumber, timestamp: timestamp,
            payload: payload)

        sequenceNumber &+= 1

        do {
            let authorized = try SessionMessageGate.wrapOutgoing(
                message, localRole: .client, connectionID: context.connectionID,
                authorizedConnectionID: context.connectionID, grant: grant)

            connection.sendSessionData(authorized.serialize(), context: context, ticket: ticket)
        } catch {
            ticket.finish()

            fail("Gamepad authorization failed: \(error)")
        }
    }

    private func fail(_ reason: String) {
        guard !closed else { return }

        close()
        onFailure(reason)
    }

    // MARK: - Properties

    let scope: SessionWorkScope

    var context: SessionContext { scope.context }

    var isActive: Bool { !closed && scope.isActive }

    // MARK: - Initialization

    init(
        scope: SessionWorkScope, connection: NearaConnection, grant: SessionGrant,
        monitor: GameControllerMonitor, onFailure: @escaping (String) -> Void
    ) {
        self.scope = scope
        self.connection = connection
        self.grant = grant
        self.monitor = monitor
        self.onFailure = onFailure
        self.startedAt = ContinuousClock().now

        monitor.onInput = { [weak self] input in self?.submit(input) }
        monitor.publishAll()
    }

    // MARK: - Methods

    /// Sends every controller as released right away, bypassing the batching.
    func releaseAll() {
        guard isActive else { return }

        monitor.publishReleased()
        flushTask?.cancel()
        flushTask = nil
        flush()
    }

    /// Tells the Mac every controller is gone, then stops.
    func disconnectAll() {
        guard isActive else { return }

        monitor.publishDisconnected()
        flushTask?.cancel()
        flushTask = nil
        flush()
    }

    func close() {
        guard !closed else { return }

        closed = true

        flushTask?.cancel()
        flushTask = nil
        monitor.onInput = nil
        budget.close()
    }
}
