//
//  GamepadInput.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation

nonisolated struct GamepadButtons: OptionSet, Equatable, Sendable {
    static let a = Self(rawValue: 1 << 0)
    static let b = Self(rawValue: 1 << 1)
    static let x = Self(rawValue: 1 << 2)
    static let y = Self(rawValue: 1 << 3)
    static let leftShoulder = Self(rawValue: 1 << 4)
    static let rightShoulder = Self(rawValue: 1 << 5)
    static let leftStick = Self(rawValue: 1 << 6)
    static let rightStick = Self(rawValue: 1 << 7)
    /// The small button left of center (Back / Select / Share).
    static let view = Self(rawValue: 1 << 8)
    /// The small button right of center (Start / Options).
    static let menu = Self(rawValue: 1 << 9)
    static let guide = Self(rawValue: 1 << 10)
    static let dpadUp = Self(rawValue: 1 << 11)
    static let dpadDown = Self(rawValue: 1 << 12)
    static let dpadLeft = Self(rawValue: 1 << 13)
    static let dpadRight = Self(rawValue: 1 << 14)

    static let allValid = Self(rawValue: (1 << 15) - 1)

    let rawValue: UInt16
}

/// The full state of one gamepad, sent whenever any input changes.
///
/// Snapshots instead of deltas: a lost or dropped packet is repaired by the
/// next one, and the Mac never has to track which button went down.
///
/// Wire format, big endian, 14 bytes:
/// slot (1), flags (1, bit 0 = connected), buttons (2), left trigger (1),
/// right trigger (1), left stick X/Y (2+2), right stick X/Y (2+2).
/// Stick Y is positive when pushed up, as GameController reports it.
nonisolated struct GamepadInput: Equatable, Sendable {
    // MARK: - Properties

    static let payloadSize = 14

    /// Player slots the Mac exposes as virtual controllers.
    static let maximumSlots = 2

    /// Sticks use the symmetric range -32767...32767, so -32768 is invalid.
    static let axisMaximum: Int16 = .max

    private static let connectedFlag: UInt8 = 0x01

    let slot: UInt8
    let isConnected: Bool
    let buttons: GamepadButtons
    let leftTrigger: UInt8
    let rightTrigger: UInt8
    let leftStickX: Int16
    let leftStickY: Int16
    let rightStickX: Int16
    let rightStickY: Int16

    var isNeutral: Bool {
        buttons.isEmpty && leftTrigger == 0 && rightTrigger == 0 && leftStickX == 0
            && leftStickY == 0 && rightStickX == 0 && rightStickY == 0
    }

    var isValid: Bool {
        guard Int(slot) < Self.maximumSlots,
            buttons.rawValue & ~GamepadButtons.allValid.rawValue == 0
        else { return false }

        // A d-pad cannot press opposite directions; the Mac reports it as a hat switch.
        guard !buttons.isSuperset(of: [.dpadUp, .dpadDown]),
            !buttons.isSuperset(of: [.dpadLeft, .dpadRight])
        else { return false }

        let axes = [leftStickX, leftStickY, rightStickX, rightStickY]
        guard axes.allSatisfy({ $0 != Int16.min }) else { return false }

        return isConnected || isNeutral
    }

    // MARK: - Initialization

    init(
        slot: UInt8, isConnected: Bool = true, buttons: GamepadButtons = [], leftTrigger: UInt8 = 0,
        rightTrigger: UInt8 = 0, leftStickX: Int16 = 0, leftStickY: Int16 = 0,
        rightStickX: Int16 = 0, rightStickY: Int16 = 0
    ) {
        self.slot = slot
        self.isConnected = isConnected
        self.buttons = buttons
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
        self.leftStickX = leftStickX
        self.leftStickY = leftStickY
        self.rightStickX = rightStickX
        self.rightStickY = rightStickY
    }

    static func disconnected(slot: UInt8) -> Self { Self(slot: slot, isConnected: false) }

    /// A connected controller with nothing pressed.
    static func neutral(slot: UInt8) -> Self { Self(slot: slot) }

    // MARK: - Methods

    /// Maps a GameController axis (-1...1, up positive) onto the wire range.
    static func quantizeAxis(_ value: Float) -> Int16 {
        guard value.isFinite else { return 0 }

        let clamped = min(max(value, -1), 1)
        return Int16((clamped * Float(axisMaximum)).rounded())
    }

    /// Maps a GameController trigger (0...1) onto 0...255.
    static func quantizeTrigger(_ value: Float) -> UInt8 {
        guard value.isFinite else { return 0 }

        let clamped = min(max(value, 0), 1)
        return UInt8((clamped * 255).rounded())
    }

    /// Removes contradictory d-pad directions a controller may report.
    static func sanitizedDpad(_ buttons: GamepadButtons) -> GamepadButtons {
        var result = buttons

        if result.isSuperset(of: [.dpadUp, .dpadDown]) { result.subtract([.dpadUp, .dpadDown]) }
        if result.isSuperset(of: [.dpadLeft, .dpadRight]) {
            result.subtract([.dpadLeft, .dpadRight])
        }

        return result
    }

    static func deserialize(_ data: Data) -> Self? {
        guard data.count == payloadSize else { return nil }

        var reader = BinaryReader(data: data)
        guard let slot = reader.readBE(UInt8.self), let flags = reader.readBE(UInt8.self),
            let rawButtons = reader.readBE(UInt16.self),
            let leftTrigger = reader.readBE(UInt8.self),
            let rightTrigger = reader.readBE(UInt8.self),
            let leftStickX = reader.readBE(Int16.self), let leftStickY = reader.readBE(Int16.self),
            let rightStickX = reader.readBE(Int16.self), let rightStickY = reader.readBE(Int16.self)
        else { return nil }

        guard flags & ~connectedFlag == 0 else { return nil }

        let input = Self(
            slot: slot, isConnected: flags & connectedFlag != 0,
            buttons: GamepadButtons(rawValue: rawButtons), leftTrigger: leftTrigger,
            rightTrigger: rightTrigger, leftStickX: leftStickX, leftStickY: leftStickY,
            rightStickX: rightStickX, rightStickY: rightStickY)

        return input.isValid ? input : nil
    }

    func serialize() -> Data? {
        guard isValid else { return nil }

        var data = Data()
        data.reserveCapacity(Self.payloadSize)
        data.appendBE(slot)
        data.appendBE(isConnected ? Self.connectedFlag : 0)
        data.appendBE(buttons.rawValue)
        data.appendBE(leftTrigger)
        data.appendBE(rightTrigger)
        data.appendBE(leftStickX)
        data.appendBE(leftStickY)
        data.appendBE(rightStickX)
        data.appendBE(rightStickY)
        return data
    }
}

/// Drops gamepad snapshots that arrive out of order or twice.
///
/// Each snapshot carries the sender's sequence number, shared by all slots.
/// Because a snapshot replaces the whole state, an older one must never be
/// applied after a newer one, so a slot only moves forward.
nonisolated struct GamepadStateFilter: Sendable {
    // MARK: - Private Properties

    private var lastSequence: [UInt32?] = Array(repeating: nil, count: GamepadInput.maximumSlots)

    // MARK: - Methods

    /// True when `sequence` is newer than the last one accepted for `slot`.
    mutating func accept(sequence: UInt32, slot: UInt8) -> Bool {
        let index = Int(slot)
        guard lastSequence.indices.contains(index) else { return false }

        if let last = lastSequence[index] {
            let delta = sequence &- last

            // Serial number arithmetic: also correct across 32-bit wraparound.
            guard delta != 0, delta < 0x8000_0000 else { return false }
        }

        lastSequence[index] = sequence
        return true
    }
}

/// Vibration the Mac asks a controller to play, sent from Mac to iPad.
///
/// It is a level, not an event: the motors keep running at these strengths
/// until the next message, and an all-zero message stops them. Wire format,
/// 5 bytes: slot, left motor (heavy), right motor (light), left trigger
/// motor, right trigger motor, each strength 0...255.
nonisolated struct GamepadRumble: Equatable, Sendable {
    // MARK: - Properties

    static let payloadSize = 5

    static func stopped(slot: UInt8) -> Self { Self(slot: slot) }

    let slot: UInt8
    let leftMotor: UInt8
    let rightMotor: UInt8
    let leftTrigger: UInt8
    let rightTrigger: UInt8

    var isStopped: Bool { leftMotor == 0 && rightMotor == 0 && leftTrigger == 0 && rightTrigger == 0 }

    var isValid: Bool { Int(slot) < GamepadInput.maximumSlots }

    // MARK: - Initialization

    init(
        slot: UInt8, leftMotor: UInt8 = 0, rightMotor: UInt8 = 0, leftTrigger: UInt8 = 0,
        rightTrigger: UInt8 = 0
    ) {
        self.slot = slot
        self.leftMotor = leftMotor
        self.rightMotor = rightMotor
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
    }

    // MARK: - Methods

    static func deserialize(_ data: Data) -> Self? {
        guard data.count == payloadSize else { return nil }

        let bytes = Array(data)
        let rumble = Self(
            slot: bytes[0], leftMotor: bytes[1], rightMotor: bytes[2], leftTrigger: bytes[3],
            rightTrigger: bytes[4])

        return rumble.isValid ? rumble : nil
    }

    func serialize() -> Data? {
        guard isValid else { return nil }

        return Data([slot, leftMotor, rightMotor, leftTrigger, rightTrigger])
    }
}
