//
//  SessionGamepadDevices.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import CoreHID
import Foundation
import os

/// Creates, feeds and removes the virtual gamepad of one player slot.
@MainActor protocol VirtualGamepadBackend: AnyObject {
    /// Makes the virtual controller appear on the Mac. False when it cannot.
    func attach(slot: Int) async -> Bool

    func dispatch(_ report: Data, slot: Int) async throws

    /// Called when the Mac's game sends vibration to the pad in `slot`.
    var onRumble: ((GamepadRumble, Duration?) -> Void)? { get set }

    /// Makes the virtual controller disappear again.
    func detach(slot: Int) async
}

/// The virtual gamepads of one session: one per player slot, attached while
/// the iPad reports a controller in that slot.
///
/// Snapshots carry the whole state, so only the newest one per slot is kept
/// while a report is being dispatched. Whenever input stops for any reason,
/// every pressed button is released before the device goes away, so a game
/// never sees a button held by a controller that no longer exists.
@MainActor final class SessionGamepadDevices {
    // MARK: - Private Properties

    private let backend: any VirtualGamepadBackend

    private var filter = GamepadStateFilter()
    private var isAccepting = true
    private var acceptanceGeneration: UInt64 = 0

    /// Newest snapshot per slot that has not been dispatched yet.
    private var pending: [GamepadInput?] = Array(repeating: nil, count: GamepadInput.maximumSlots)
    private var latestConnected = Array(repeating: false, count: GamepadInput.maximumSlots)
    private var attached = Array(repeating: false, count: GamepadInput.maximumSlots)
    /// Slots whose device could not be created; retried only after the
    /// controller disconnects and reconnects, not on every snapshot.
    private var attachFailed = Array(repeating: false, count: GamepadInput.maximumSlots)

    private var drainTask: Task<Void, Never>?

    /// Pending end of a timed vibration, per slot.
    private var rumbleTimeouts: [Task<Void, Never>?] = Array(
        repeating: nil, count: GamepadInput.maximumSlots)
    private var rumbling = Array(repeating: false, count: GamepadInput.maximumSlots)

    // MARK: - Properties

    /// Vibration to play on the iPad's controller. Also called with a stopped
    /// level when a pad goes away, so the motors never outlive it.
    var onRumble: ((GamepadRumble) -> Void)?

    // MARK: - Private Methods

    private func handleRumble(_ rumble: GamepadRumble, duration: Duration?) {
        let slot = Int(rumble.slot)

        guard isAccepting, attached[slot] else { return }

        rumbleTimeouts[slot]?.cancel()
        rumbleTimeouts[slot] = nil
        emitRumble(rumble)

        guard let duration, !rumble.isStopped else { return }

        // A game that sends a timed effect expects the pad to stop by itself.
        rumbleTimeouts[slot] = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }

            self?.emitRumble(.stopped(slot: rumble.slot))
        }
    }

    private func emitRumble(_ rumble: GamepadRumble) {
        let slot = Int(rumble.slot)

        guard rumbling[slot] || !rumble.isStopped else { return }

        rumbling[slot] = !rumble.isStopped
        onRumble?(rumble)
    }

    private func stopRumble(slot: Int) {
        rumbleTimeouts[slot]?.cancel()
        rumbleTimeouts[slot] = nil
        emitRumble(.stopped(slot: UInt8(slot)))
    }

    private func startDrainIfNeeded() {
        guard drainTask == nil else { return }

        drainTask = Task { @MainActor in
            defer { drainTask = nil }

            while let (slot, input) = takeNextPending() { await apply(input, slot: slot) }
        }
    }

    private func takeNextPending() -> (Int, GamepadInput)? {
        for slot in pending.indices {
            if let input = pending[slot] {
                pending[slot] = nil
                return (slot, input)
            }
        }

        return nil
    }

    private func apply(_ input: GamepadInput, slot: Int) async {
        if input.isConnected {
            let generation = acceptanceGeneration
            guard isAccepting, !attachFailed[slot] else { return }

            if !attached[slot] {
                guard await backend.attach(slot: slot) else {
                    attachFailed[slot] = true
                    NearaLog.input.warning(
                        "Virtual gamepad \(slot + 1, privacy: .public) could not be created")
                    return
                }

                guard isAccepting, acceptanceGeneration == generation else {
                    await backend.detach(slot: slot)
                    return
                }

                attached[slot] = true
            }

            guard isAccepting, acceptanceGeneration == generation else { return }

            await dispatch(VirtualGamepadReports.build(input), slot: slot)
        } else {
            attachFailed[slot] = false
            await removeDevice(slot: slot)
        }
    }

    private func dispatch(_ report: Data, slot: Int) async {
        do { try await backend.dispatch(report, slot: slot) } catch {
            NearaLog.input.error(
                "Gamepad report failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Releases everything, then detaches. The flag is cleared first so a
    /// concurrent caller does not detach the same device twice.
    private func removeDevice(slot: Int) async {
        guard attached[slot] else { return }

        attached[slot] = false
        stopRumble(slot: slot)

        await dispatch(VirtualGamepadReports.neutral, slot: slot)
        await backend.detach(slot: slot)
    }

    // MARK: - Initialization

    init(backend: any VirtualGamepadBackend) {
        self.backend = backend

        backend.onRumble = { [weak self] rumble, duration in
            self?.handleRumble(rumble, duration: duration)
        }
    }

    // MARK: - Methods

    /// Applies a snapshot. False when it was stale, a duplicate, or the
    /// session no longer takes input.
    @discardableResult func receive(_ input: GamepadInput, sequence: UInt32) -> Bool {
        guard isAccepting, filter.accept(sequence: sequence, slot: input.slot) else {
            return false
        }

        let slot = Int(input.slot)
        latestConnected[slot] = input.isConnected
        pending[slot] = input
        startDrainIfNeeded()

        return true
    }

    /// Releases every button and stick of the connected controllers without
    /// removing them, for when the iPad goes quiet.
    func releaseInput() {
        guard isAccepting else { return }

        for slot in latestConnected.indices where latestConnected[slot] {
            pending[slot] = .neutral(slot: UInt8(slot))
        }

        startDrainIfNeeded()
    }

    /// Takes input again after `stopAccepting()`, for a regranted permission.
    /// The iPad starts a new sender, so its sequence numbers start over.
    func startAccepting() {
        guard !isAccepting else { return }

        acceptanceGeneration &+= 1
        filter = GamepadStateFilter()
        isAccepting = true
    }

    /// Synchronously stops taking input. Follow with `removeAll()`.
    func stopAccepting() {
        acceptanceGeneration &+= 1
        isAccepting = false

        for slot in pending.indices {
            pending[slot] = nil
            stopRumble(slot: slot)
        }
    }

    /// Releases all input and removes every virtual gamepad.
    func removeAll() async {
        stopAccepting()

        let generation = acceptanceGeneration

        if let drainTask { await drainTask.value }

        guard acceptanceGeneration == generation else { return }

        for slot in attached.indices {
            guard acceptanceGeneration == generation else { return }
            await removeDevice(slot: slot)
        }

        guard acceptanceGeneration == generation else { return }

        latestConnected = Array(repeating: false, count: GamepadInput.maximumSlots)
    }
}

// MARK: - CoreHID backend

@MainActor final class CoreHIDGamepadBackend: VirtualGamepadBackend {
    // MARK: - Private Properties

    private var devices: [Int: HIDVirtualDevice] = [:]

    var onRumble: ((GamepadRumble, Duration?) -> Void)?

    // MARK: - Methods

    func attach(slot: Int) async -> Bool {
        guard
            let device = HIDVirtualDevice(
                properties: .init(
                    descriptor: VirtualGamepadReports.descriptor,
                    vendorID: VirtualGamepadReports.vendorID,
                    productID: VirtualGamepadReports.productID, product: "Neara Virtual Gamepad",
                    manufacturer: "Neara", serialNumber: "neara-gamepad-\(slot + 1)",
                    extraProperties: [:]))
        else { return false }

        await device.activate(
            delegate: GamepadDeviceDelegate(slot: UInt8(slot)) { [weak self] rumble, duration in
                self?.onRumble?(rumble, duration)
            })

        do {
            try await device.dispatchInputReport(
                data: VirtualGamepadReports.neutral, timestamp: .now)
        } catch {
            NearaLog.input.error(
                "Virtual gamepad failed its first report: \(String(describing: error), privacy: .public)"
            )
            return false
        }

        devices[slot] = device
        NearaLog.input.info("Virtual gamepad \(slot + 1, privacy: .public) attached")
        return true
    }

    func dispatch(_ report: Data, slot: Int) async throws {
        guard let device = devices[slot] else { return }

        try await device.dispatchInputReport(data: report, timestamp: .now)
    }

    func detach(slot: Int) async {
        // Dropping the last reference removes the device from the system.
        devices[slot] = nil
        NearaLog.input.info("Virtual gamepad \(slot + 1, privacy: .public) detached")
    }
}

enum GamepadDeviceError: Error { case unsupportedReport }

/// Receives the vibration a game sends to one virtual pad.
final class GamepadDeviceDelegate: HIDVirtualDeviceDelegate {
    // MARK: - Private Properties

    private let slot: UInt8
    private let onRumble: @MainActor @Sendable (GamepadRumble, Duration?) -> Void

    // MARK: - Initialization

    init(
        slot: UInt8, onRumble: @escaping @MainActor @Sendable (GamepadRumble, Duration?) -> Void
    ) {
        self.slot = slot
        self.onRumble = onRumble
    }

    // MARK: - Methods

    func hidVirtualDevice(
        _ device: HIDVirtualDevice, receivedSetReportRequestOfType type: HIDReportType,
        id: HIDReportID?, data: Data
    ) async throws {
        guard type == .output,
            let parsed = VirtualGamepadReports.rumble(
                fromOutputReport: data, slot: slot)
        else { throw GamepadDeviceError.unsupportedReport }

        await onRumble(parsed.rumble, parsed.duration)
    }

    func hidVirtualDevice(
        _ device: HIDVirtualDevice, receivedGetReportRequestOfType type: HIDReportType,
        id: HIDReportID?, maxSize: Int
    ) async throws -> Data {
        NearaLog.input.info(
            "Gamepad \(self.slot + 1, privacy: .public) get report type=\(String(describing: type), privacy: .public) id=\(String(describing: id), privacy: .public)"
        )
        throw GamepadDeviceError.unsupportedReport
    }
}
