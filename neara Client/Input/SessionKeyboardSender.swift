//
//  SessionKeyboardSender.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

internal import Combine
import Foundation

@MainActor final class SessionKeyboardSender: ObservableObject {
    // MARK: - Private Properties

    private let connection: NearaConnection
    private let grant: SessionGrant

    private let budget = VideoSubmissionBudget(limit: 32)

    private let onFailure: (String) -> Void
    private let clock = ContinuousClock()
    private let startedAt: ContinuousClock.Instant

    private var sequenceNumber: UInt32 = 0
    private var closed = false
    private var merger = KeyboardStateMerger()

    private var lastSubmittedSnapshot: KeyboardInput = .released

    private var virtualKeyboardOwner: UUID?

    // MARK: - Private Methods

    private func transmit(_ input: KeyboardInput) {
        guard isActive else { return }

        guard let payload = input.serialize() else {
            fail("Invalid keyboard snapshot")
            return
        }

        guard let ticket = budget.acquire() else {
            fail("Keyboard submission budget exhausted")
            return
        }

        let elapsed = startedAt.duration(to: clock.now)

        let components = elapsed.components

        let timestamp =
            UInt64(max(0, components.seconds)) * 1_000_000 + UInt64(max(0, components.attoseconds))
            / 1_000_000_000_000

        let message = StreamMessage(
            type: .keyboardInput, flags: [], sequenceNumber: sequenceNumber, timestamp: timestamp,
            payload: payload)

        sequenceNumber &+= 1

        do {
            let authorized = try SessionMessageGate.wrapOutgoing(
                message, localRole: .client, connectionID: context.connectionID,
                authorizedConnectionID: context.connectionID, grant: grant)

            connection.sendSessionData(authorized.serialize(), context: context, ticket: ticket)

        } catch {
            ticket.finish()

            fail("Keyboard authorization failed: \(error)")
        }
    }

    private func publishSnapshot() {
        guard isActive else { return }

        let snapshot = merger.snapshot

        guard snapshot.isValid else {
            fail("Invalid merged keyboard snapshot")
            return
        }

        if effectiveModifiers != snapshot.modifiers { effectiveModifiers = snapshot.modifiers }
        if effectiveFn != snapshot.fnPressed { effectiveFn = snapshot.fnPressed }

        guard snapshot != lastSubmittedSnapshot else { return }

        let previousKeys = lastSubmittedSnapshot.keys

        lastSubmittedSnapshot = snapshot

        transmit(snapshot)

        if isActive, !previousKeys.subtracting(snapshot.keys).isEmpty { onOrdinaryKeyReleased?() }
    }

    private func fail(_ reason: String) {
        guard !closed else { return }

        close()
        onFailure(reason)
    }

    // MARK: - Properties

    let scope: SessionWorkScope

    @Published private(set) var effectiveModifiers: UInt8 = 0
    @Published private(set) var effectiveFn = false
    var onOrdinaryKeyReleased: (() -> Void)?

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

    func send(_ input: KeyboardInput) {
        guard isActive else { return }

        merger.setPhysical(input)

        publishSnapshot()
    }

    func setVirtualModifiers(_ modifiers: UInt8) {
        guard isActive else { return }
        guard virtualKeyboardOwner == nil else { return }

        merger.setVirtualModifiers(modifiers)

        publishSnapshot()
    }

    func setVirtualKeys(_ keys: Set<UInt8>) {
        guard isActive else { return }

        guard keys.allSatisfy({ KeyboardInput.isSupportedUsage($0) }) else {
            fail("Invalid virtual keyboard usage")
            return
        }

        merger.setVirtualKeys(keys)

        publishSnapshot()
    }

    func releaseVirtualModifiers() {
        guard virtualKeyboardOwner == nil else { return }
        merger.releaseVirtualModifiers()

        publishSnapshot()
    }

    func releaseVirtualKeys() {
        merger.releaseVirtualKeys()

        publishSnapshot()
    }

    func setRowState(modifiers: UInt8, fn: Bool, keys: Set<UInt8>) {
        guard isActive else { return }

        guard keys.allSatisfy({ KeyboardInput.isSupportedUsage($0) }) else {
            fail("Invalid row keyboard usage")
            return
        }

        merger.setRow(modifiers: modifiers, fn: fn, keys: keys)

        publishSnapshot()
    }

    func releaseAll() {
        virtualKeyboardOwner = nil
        merger.releaseAll()

        publishSnapshot()
    }

    func close() {
        guard !closed else { return }

        closed = true

        virtualKeyboardOwner = nil
        merger.releaseAll()
        effectiveModifiers = 0
        effectiveFn = false

        budget.close()
    }

    func activateVirtualKeyboard(_ owner: UUID) {
        guard isActive else { return }

        guard virtualKeyboardOwner != owner else { return }

        virtualKeyboardOwner = owner

        merger.releaseVirtual()
        publishSnapshot()
    }

    func deactivateVirtualKeyboard(_ owner: UUID) {
        guard virtualKeyboardOwner == owner else { return }

        virtualKeyboardOwner = nil

        merger.releaseVirtual()
        publishSnapshot()
    }

    func invalidateVirtualKeyboard() {
        virtualKeyboardOwner = nil

        merger.releaseVirtual()
        publishSnapshot()
    }

    func updateVirtualKeyboard(_ snapshot: OnScreenKeyboardSnapshot, owner: UUID) {
        guard isActive, virtualKeyboardOwner == owner else { return }

        merger.setVirtualSnapshot(snapshot)

        publishSnapshot()
    }

    func releasePhysicalKeys() {
        merger.releasePhysical()
        publishSnapshot()
    }

    func tapShortcut(modifiers: UInt8 = 0, keys: Set<UInt8>, fnPressed: Bool = false) {
        guard isActive else { return }

        let pressed = KeyboardInput(modifiers: modifiers, keys: keys, fnPressed: fnPressed)
        guard pressed.isValid else { return }

        lastSubmittedSnapshot = pressed
        transmit(pressed)

        Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(45)) } catch { return }

            guard let self, self.isActive else { return }

            let restored = self.merger.snapshot
            self.lastSubmittedSnapshot = restored
            self.transmit(restored)
        }
    }
}
