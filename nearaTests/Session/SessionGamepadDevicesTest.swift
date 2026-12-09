//
//  SessionGamepadDevicesTest.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import Testing

@testable import neara_Server

@MainActor private final class RecordingGamepadBackend: VirtualGamepadBackend {
    enum Event: Equatable {
        case attach(Int)
        case report(Int, Data)
        case detach(Int)
    }

    private(set) var events: [Event] = []
    var canAttach = true
    var onRumble: ((GamepadRumble, Duration?) -> Void)?

    var reports: [(slot: Int, report: Data)] {
        events.compactMap {
            if case .report(let slot, let data) = $0 { return (slot, data) }
            return nil
        }
    }

    func attach(slot: Int) async -> Bool {
        guard canAttach else { return false }

        events.append(.attach(slot))
        return true
    }

    func dispatch(_ report: Data, slot: Int) async throws { events.append(.report(slot, report)) }

    func detach(slot: Int) async { events.append(.detach(slot)) }
}

@MainActor @Suite struct SessionGamepadDevicesTest {
    private let backend = RecordingGamepadBackend()
    private let devices: SessionGamepadDevices

    init() { devices = SessionGamepadDevices(backend: backend) }

    /// Lets the drain task run to completion.
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    private func pressedA(slot: UInt8 = 0) -> GamepadInput {
        GamepadInput(slot: slot, buttons: .a)
    }

    @Test func firstSnapshotAttachesTheDeviceAndSendsTheState() async {
        devices.receive(pressedA(), sequence: 0)
        await settle()

        #expect(
            backend.events == [
                .attach(0), .report(0, VirtualGamepadReports.build(pressedA())),
            ])
    }

    @Test func staleAndDuplicateSnapshotsAreDropped() async {
        #expect(devices.receive(pressedA(), sequence: 5))
        #expect(!devices.receive(.neutral(slot: 0), sequence: 5))
        #expect(!devices.receive(.neutral(slot: 0), sequence: 4))
        await settle()

        #expect(backend.reports.count == 1)
        #expect(backend.reports[0].report == VirtualGamepadReports.build(pressedA()))
    }

    @Test func disconnectReleasesButtonsThenRemovesTheDevice() async {
        devices.receive(pressedA(), sequence: 0)
        await settle()
        devices.receive(.disconnected(slot: 0), sequence: 1)
        await settle()

        #expect(
            Array(backend.events.suffix(2)) == [
                .report(0, VirtualGamepadReports.neutral), .detach(0),
            ])
    }

    @Test func rumbleIsForwardedAndStoppedWhenThePadGoesAway() async {
        var received: [GamepadRumble] = []
        devices.onRumble = { received.append($0) }

        devices.receive(pressedA(), sequence: 0)
        await settle()

        let rumble = GamepadRumble(slot: 0, leftMotor: 200)
        backend.onRumble?(rumble, nil)
        #expect(received == [rumble])

        devices.receive(.disconnected(slot: 0), sequence: 1)
        await settle()
        #expect(received.last == .stopped(slot: 0))
    }

    @Test func timedRumbleStopsByItself() async throws {
        var received: [GamepadRumble] = []
        devices.onRumble = { received.append($0) }

        devices.receive(pressedA(), sequence: 0)
        await settle()

        backend.onRumble?(GamepadRumble(slot: 0, leftMotor: 200), .milliseconds(30))
        try await Task.sleep(for: .milliseconds(200))

        #expect(received.last == .stopped(slot: 0))
        #expect(received.count == 2)
    }

    @Test func rumbleForAnAbsentPadIsDropped() async {
        var received: [GamepadRumble] = []
        devices.onRumble = { received.append($0) }

        backend.onRumble?(GamepadRumble(slot: 0, leftMotor: 200), nil)

        #expect(received.isEmpty)
    }

    @Test func removeAllStopsRunningRumble() async {
        var received: [GamepadRumble] = []
        devices.onRumble = { received.append($0) }

        devices.receive(pressedA(), sequence: 0)
        await settle()
        backend.onRumble?(GamepadRumble(slot: 0, rightMotor: 90), nil)

        await devices.removeAll()

        #expect(received.last == .stopped(slot: 0))
    }

    @Test func slotsAreIndependentDevices() async {
        devices.receive(pressedA(slot: 0), sequence: 0)
        devices.receive(pressedA(slot: 1), sequence: 1)
        await settle()

        #expect(backend.events.contains(.attach(0)))
        #expect(backend.events.contains(.attach(1)))
    }

    @Test func removeAllReleasesEveryButtonBeforeDetaching() async {
        devices.receive(pressedA(slot: 0), sequence: 0)
        devices.receive(pressedA(slot: 1), sequence: 1)
        await settle()

        await devices.removeAll()

        let neutral = VirtualGamepadReports.neutral
        for slot in 0..<2 {
            let slotEvents = backend.events.filter {
                switch $0 {
                case .attach(let s), .detach(let s), .report(let s, _): return s == slot
                }
            }

            #expect(Array(slotEvents.suffix(2)) == [.report(slot, neutral), .detach(slot)])
        }
    }

    @Test func removeAllDropsQueuedSnapshots() async {
        devices.receive(pressedA(), sequence: 0)
        await devices.removeAll()

        // Teardown closes admission before the queued press is ever dispatched.
        #expect(backend.events.isEmpty)

        let reportsBefore = backend.reports.count
        await settle()
        #expect(backend.reports.count == reportsBefore)
    }

    @Test func nothingIsAcceptedAfterTeardown() async {
        devices.receive(pressedA(), sequence: 0)
        await devices.removeAll()
        let eventsAtTeardown = backend.events

        #expect(!devices.receive(pressedA(), sequence: 1))
        await settle()

        #expect(backend.events == eventsAtTeardown)
    }

    @Test func removeAllIsIdempotent() async {
        devices.receive(pressedA(), sequence: 0)
        await settle()

        await devices.removeAll()
        await devices.removeAll()

        #expect(backend.events.filter { $0 == .detach(0) }.count == 1)
    }

    @Test func releaseInputKeepsDevicesButClearsTheState() async {
        devices.receive(pressedA(), sequence: 0)
        await settle()

        devices.releaseInput()
        await settle()

        #expect(backend.reports.last?.report == VirtualGamepadReports.neutral)
        #expect(!backend.events.contains(.detach(0)))
    }

    @Test func releaseInputIgnoresControllersThatAreNotConnected() async {
        devices.releaseInput()
        await settle()

        #expect(backend.events.isEmpty)
    }

    @Test func regrantedPermissionStartsANewSequence() async {
        devices.receive(pressedA(), sequence: 100)
        await devices.removeAll()

        devices.startAccepting()
        #expect(devices.receive(pressedA(), sequence: 0))
        await settle()

        #expect(backend.events.contains(.attach(0)))
    }

    @Test func failedAttachIsNotRetriedUntilTheControllerReconnects() async {
        backend.canAttach = false
        devices.receive(pressedA(), sequence: 0)
        devices.receive(.neutral(slot: 0), sequence: 1)
        await settle()
        #expect(backend.events.isEmpty)

        backend.canAttach = true
        devices.receive(pressedA(), sequence: 2)
        await settle()
        #expect(backend.events.isEmpty)

        devices.receive(.disconnected(slot: 0), sequence: 3)
        await settle()
        devices.receive(pressedA(), sequence: 4)
        await settle()
        #expect(backend.events.contains(.attach(0)))
    }
}
