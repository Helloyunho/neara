//
//  GameControllerMonitor.swift
//  neara Client
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import GameController
import Observation
import os

/// Watches the game controllers attached to the iPad and assigns each one a
/// player slot, the same slot the Mac's virtual gamepad will use.
@MainActor @Observable final class GameControllerMonitor {
    // MARK: - Types

    struct Entry: Identifiable, Equatable {
        let id: ObjectIdentifier
        let name: String
        /// Nil for a controller beyond the slots the Mac offers.
        let slot: Int?
    }

    // MARK: - Private Properties

    @ObservationIgnored private var controllers: [GCController] = []
    @ObservationIgnored private var observers: [Task<Void, Never>] = []
    @ObservationIgnored private var rumblePlayers: [ObjectIdentifier: GamepadRumblePlayer] = [:]

    // MARK: - Properties

    private(set) var entries: [Entry] = []

    /// Called with a full snapshot whenever a controller's input changes,
    /// and with a disconnected snapshot when it leaves.
    @ObservationIgnored var onInput: ((GamepadInput) -> Void)?

    // MARK: - Private Methods

    private static func snapshot(of gamepad: GCExtendedGamepad, slot: Int) -> GamepadInput {
        var buttons: GamepadButtons = []

        func set(_ button: GamepadButtons, _ input: GCControllerButtonInput?) {
            if input?.isPressed == true { buttons.insert(button) }
        }

        set(.a, gamepad.buttonA)
        set(.b, gamepad.buttonB)
        set(.x, gamepad.buttonX)
        set(.y, gamepad.buttonY)
        set(.leftShoulder, gamepad.leftShoulder)
        set(.rightShoulder, gamepad.rightShoulder)
        set(.leftStick, gamepad.leftThumbstickButton)
        set(.rightStick, gamepad.rightThumbstickButton)
        set(.view, gamepad.buttonOptions)
        set(.menu, gamepad.buttonMenu)
        set(.guide, gamepad.buttonHome)
        set(.dpadUp, gamepad.dpad.up)
        set(.dpadDown, gamepad.dpad.down)
        set(.dpadLeft, gamepad.dpad.left)
        set(.dpadRight, gamepad.dpad.right)

        return GamepadInput(
            slot: UInt8(slot), buttons: GamepadInput.sanitizedDpad(buttons),
            leftTrigger: GamepadInput.quantizeTrigger(gamepad.leftTrigger.value),
            rightTrigger: GamepadInput.quantizeTrigger(gamepad.rightTrigger.value),
            leftStickX: GamepadInput.quantizeAxis(gamepad.leftThumbstick.xAxis.value),
            leftStickY: GamepadInput.quantizeAxis(gamepad.leftThumbstick.yAxis.value),
            rightStickX: GamepadInput.quantizeAxis(gamepad.rightThumbstick.xAxis.value),
            rightStickY: GamepadInput.quantizeAxis(gamepad.rightThumbstick.yAxis.value))
    }

    private func slot(of controller: GCController) -> Int? {
        controllers.firstIndex(of: controller).flatMap {
            $0 < GamepadInput.maximumSlots ? $0 : nil
        }
    }

    private func controllerConnected(_ controller: GCController) {
        guard let gamepad = controller.extendedGamepad, !controllers.contains(controller) else {
            return
        }

        controllers.append(controller)

        if let player = GamepadRumblePlayer(controller: controller) {
            rumblePlayers[ObjectIdentifier(controller)] = player
        }

        // The slot is looked up on every change: it moves when an earlier controller leaves.
        gamepad.valueChangedHandler = { [weak self, weak controller] gamepad, _ in
            guard let self, let controller else { return }

            MainActor.assumeIsolated {
                guard let slot = self.slot(of: controller) else { return }

                self.onInput?(Self.snapshot(of: gamepad, slot: slot))
            }
        }

        if let slot = slot(of: controller) { publishSlot(slot) }

        refreshEntries()
    }

    private func controllerDisconnected(_ controller: GCController) {
        guard let index = controllers.firstIndex(of: controller) else { return }

        let previousSlots = controllers.indices.filter { $0 < GamepadInput.maximumSlots }
        controller.extendedGamepad?.valueChangedHandler = nil
        rumblePlayers.removeValue(forKey: ObjectIdentifier(controller))?.stop()
        controllers.remove(at: index)

        // Later controllers move up a slot, so every slot from here on
        // reports its new occupant, or empties out.
        for oldSlot in previousSlots where oldSlot >= index { publishSlot(oldSlot) }

        refreshEntries()
    }

    private func publishSlot(_ slot: Int) {
        guard slot < GamepadInput.maximumSlots else { return }

        if slot < controllers.count, let gamepad = controllers[slot].extendedGamepad {
            controllers[slot].playerIndex = GCControllerPlayerIndex(rawValue: slot) ?? .indexUnset
            onInput?(Self.snapshot(of: gamepad, slot: slot))
        } else {
            onInput?(.disconnected(slot: UInt8(slot)))
        }
    }

    private func refreshEntries() {
        entries = controllers.enumerated().map { index, controller in
            Entry(
                id: ObjectIdentifier(controller),
                name: controller.vendorName ?? String(localized: "Game controller"),
                slot: index < GamepadInput.maximumSlots ? index : nil)
        }
    }

    // MARK: - Methods

    func start() {
        guard observers.isEmpty else { return }

        for controller in GCController.controllers() { controllerConnected(controller) }

        observers = [
            Task { @MainActor [weak self] in
                for await notification in NotificationCenter.default.notifications(
                    named: .GCControllerDidConnect)
                {
                    guard let controller = notification.object as? GCController else { continue }

                    self?.controllerConnected(controller)
                }
            },
            Task { @MainActor [weak self] in
                for await notification in NotificationCenter.default.notifications(
                    named: .GCControllerDidDisconnect)
                {
                    guard let controller = notification.object as? GCController else { continue }

                    self?.controllerDisconnected(controller)
                }
            },
        ]
    }

    /// Vibrates the controller in the rumble's slot.
    func applyRumble(_ rumble: GamepadRumble) {
        let slot = Int(rumble.slot)

        guard slot < controllers.count else { return }

        let controller = controllers[slot]
        let key = ObjectIdentifier(controller)

        if rumblePlayers[key] == nil {
            guard !rumble.isStopped else { return }

            guard let player = GamepadRumblePlayer(controller: controller) else {
                NearaLog.input.warning(
                    "Controller \(controller.vendorName ?? "unknown", privacy: .public) has no usable haptics (haptics available: \(controller.haptics != nil, privacy: .public))"
                )
                return
            }

            rumblePlayers[key] = player
        }

        rumblePlayers[key]?.apply(rumble)
    }

    func stopAllRumble() {
        for player in rumblePlayers.values { player.stop() }
    }

    /// Reports every slot again, for a sender that just started.
    func publishAll() {
        for slot in 0..<GamepadInput.maximumSlots where slot < controllers.count {
            publishSlot(slot)
        }
    }

    /// Reports every occupied slot as released, so no button stays held on the Mac.
    func publishReleased() {
        for slot in 0..<min(controllers.count, GamepadInput.maximumSlots) {
            onInput?(.neutral(slot: UInt8(slot)))
        }
    }

    /// Reports every occupied slot as gone.
    func publishDisconnected() {
        for slot in 0..<min(controllers.count, GamepadInput.maximumSlots) {
            onInput?(.disconnected(slot: UInt8(slot)))
        }
    }
}
