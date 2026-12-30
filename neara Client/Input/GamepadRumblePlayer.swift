//
//  GamepadRumblePlayer.swift
//  neara Client
//
//  Created by Helloyunho on 12/8/26.
//

import CoreHaptics
import Foundation
import GameController
import os

/// Plays the vibration the Mac's game asks for on one physical controller.
///
/// Each motor (the two handles and the two triggers) gets its own haptic
/// engine, since GameController offers them per locality. A controller that
/// exposes only a single actuator is driven by the strongest of the four
/// requested levels.
@MainActor final class GamepadRumblePlayer {
    // MARK: - Types

    /// One haptic engine, created the first time its motor is asked to move:
    /// engines for motors a game never uses would only add load to the system's
    /// haptics service.
    private final class Motor {
        let locality: GCHapticsLocality
        var engine: CHHapticEngine?
        var player: CHHapticPatternPlayer?
        var level: UInt8 = 0

        init(locality: GCHapticsLocality) { self.locality = locality }
    }

    // MARK: - Private Properties

    private let haptics: GCDeviceHaptics
    private let leftHandle: Motor
    private let rightHandle: Motor
    private let leftTrigger: Motor
    private let rightTrigger: Motor
    /// Used when the controller reports no separate handles.
    private let single: Motor
    /// Set once a handle motor cannot start, so the default motor takes over.
    private var handlesFailed = false

    // MARK: - Private Methods

    private func ensureEngine(for motor: Motor) -> CHHapticEngine? {
        if let engine = motor.engine { return engine }

        guard let engine = haptics.createEngine(withLocality: motor.locality) else { return nil }

        engine.isAutoShutdownEnabled = false

        // After the system stops or resets the engine its players are gone.
        engine.resetHandler = { [weak self, weak motor] in
            Task { @MainActor in
                guard let motor else { return }

                motor.player = nil
                let level = motor.level
                motor.level = 0
                self?.set(level, on: motor)
            }
        }
        engine.stoppedHandler = { [weak motor] _ in
            Task { @MainActor in
                motor?.player = nil
                motor?.level = 0
            }
        }

        motor.engine = engine

        return engine
    }

    private func set(_ level: UInt8, on motor: Motor) {
        guard motor.level != level else { return }

        motor.level = level

        do {
            if level == 0 {
                try motor.player?.stop(atTime: CHHapticTimeImmediate)
                return
            }

            if motor.player == nil {
                guard let engine = ensureEngine(for: motor) else {
                    motor.level = 0
                    return
                }

                try engine.start()

                let event = CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: 1)
                    ], relativeTime: 0, duration: 30)

                let player = try engine.makePlayer(
                    with: CHHapticPattern(events: [event], parameters: []))
                try player.start(atTime: CHHapticTimeImmediate)
                motor.player = player
            }

            try motor.player?.sendParameters(
                [
                    CHHapticDynamicParameter(
                        parameterID: .hapticIntensityControl, value: Float(level) / 255,
                        relativeTime: 0)
                ], atTime: CHHapticTimeImmediate)
        } catch {
            motor.level = 0
            motor.player = nil
            motor.engine = nil
            if motor === leftHandle || motor === rightHandle { handlesFailed = true }
            NearaLog.input.warning(
                "Controller haptics failed (\(motor.locality.rawValue, privacy: .public)): \(String(describing: error), privacy: .public)"
            )
        }
    }

    // MARK: - Initialization

    init?(controller: GCController) {
        guard let haptics = controller.haptics else { return nil }

        self.haptics = haptics
        leftHandle = Motor(locality: .leftHandle)
        rightHandle = Motor(locality: .rightHandle)
        leftTrigger = Motor(locality: .leftTrigger)
        rightTrigger = Motor(locality: .rightTrigger)

        let fallbackLocality: GCHapticsLocality
        if haptics.supportedLocalities.contains(.handles) {
            fallbackLocality = .handles
        } else if haptics.supportedLocalities.contains(.all) {
            fallbackLocality = .all
        } else {
            fallbackLocality = .default
        }
        single = Motor(locality: fallbackLocality)
        handlesFailed =
            !(haptics.supportedLocalities.contains(.leftHandle)
            || haptics.supportedLocalities.contains(.rightHandle))
    }

    // MARK: - Methods

    func apply(_ rumble: GamepadRumble) {
        if handlesFailed {
            set(
                max(rumble.leftMotor, rumble.rightMotor, rumble.leftTrigger, rumble.rightTrigger),
                on: single)
            return
        }

        set(rumble.leftMotor, on: leftHandle)
        set(rumble.rightMotor, on: rightHandle)
        set(rumble.leftTrigger, on: leftTrigger)
        set(rumble.rightTrigger, on: rightTrigger)
    }

    func stop() {
        for motor in [leftHandle, rightHandle, leftTrigger, rightTrigger, single] {
            set(0, on: motor)
            motor.engine?.stop(completionHandler: nil)
            motor.player = nil
            motor.engine = nil
            motor.level = 0
        }
    }
}
