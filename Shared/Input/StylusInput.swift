//
//  StylusInput.swift
//  neara
//
//  Created by Helloyunho on 12/6/26.
//

import CoreGraphics
import Foundation

nonisolated struct StylusFlags: OptionSet, Equatable, Sendable {
    static let tip = Self(rawValue: 1 << 0)
    static let inRange = Self(rawValue: 1 << 1)
    static let barrelSwitch = Self(rawValue: 1 << 2)
    static let eraser = Self(rawValue: 1 << 3)
    static let allValid: StylusFlags = [.tip, .inRange, .barrelSwitch, .eraser]

    let rawValue: UInt8
}

nonisolated struct StylusInput: Equatable, Sendable {
    // MARK: - Properties

    static let payloadSize = 11
    static let maxPressure: UInt16 = 4095
    static let minTiltDegrees: Int8 = -90
    static let maxTiltDegrees: Int8 = 90
    static let maxTwistDegrees: UInt16 = 359
    static let released = StylusInput(
        flags: [], x: 0, y: 0, pressure: 0, tiltX: 0, tiltY: 0, twist: 0)

    let flags: StylusFlags
    let x: UInt16
    let y: UInt16
    let pressure: UInt16
    let tiltX: Int8
    let tiltY: Int8
    let twist: UInt16

    var isValid: Bool {
        guard (flags.rawValue & ~StylusFlags.allValid.rawValue) == 0,
            !flags.contains(.tip) || flags.contains(.inRange),
            flags.contains(.tip) || pressure == 0, x <= TouchInput.maxCoordinate,
            y <= TouchInput.maxCoordinate, pressure <= Self.maxPressure,
            (Self.minTiltDegrees...Self.maxTiltDegrees).contains(tiltX),
            (Self.minTiltDegrees...Self.maxTiltDegrees).contains(tiltY),
            twist <= Self.maxTwistDegrees
        else { return false }

        return true
    }

    // MARK: - Methods

    static func deserialize(_ data: Data) -> Self? {
        guard data.count == payloadSize else { return nil }

        var reader = BinaryReader(data: data)
        guard let rawFlags = reader.readBE(UInt8.self), let x = reader.readBE(UInt16.self),
            let y = reader.readBE(UInt16.self), let pressure = reader.readBE(UInt16.self),
            let tiltX = reader.readBE(Int8.self), let tiltY = reader.readBE(Int8.self),
            let twist = reader.readBE(UInt16.self)
        else { return nil }

        let input = StylusInput(
            flags: StylusFlags(rawValue: rawFlags), x: x, y: y, pressure: pressure, tiltX: tiltX,
            tiltY: tiltY, twist: twist)
        return input.isValid ? input : nil
    }

    static func normalizePressure(force: Double, maximumPossibleForce: Double, gamma: Double = 0.6)
        -> UInt16
    {
        guard force.isFinite, maximumPossibleForce.isFinite, maximumPossibleForce > 0 else {
            return 0
        }

        let linear = min(max(force / maximumPossibleForce, 0), 1)
        if linear == 0 { return 0 }

        let curved = pow(linear, gamma)
        return UInt16((curved * Double(maxPressure)).rounded())
    }

    static func tiltDegrees(altitude: Double, azimuthUnitVector: CGVector) -> (x: Int8, y: Int8) {
        guard altitude.isFinite, azimuthUnitVector.dx.isFinite, azimuthUnitVector.dy.isFinite else {
            return (0, 0)
        }

        let cosA = cos(altitude)
        let sinA = sin(altitude)
        let tx = atan2(cosA * azimuthUnitVector.dx, sinA) * 180.0 / .pi
        let ty = atan2(cosA * azimuthUnitVector.dy, sinA) * 180.0 / .pi

        let minDeg = Double(minTiltDegrees)
        let maxDeg = Double(maxTiltDegrees)

        let clampedX = min(max(tx, minDeg), maxDeg)
        let clampedY = min(max(ty, minDeg), maxDeg)
        return (Int8(clampedX.rounded()), Int8(clampedY.rounded()))
    }

    static func normalizeTwist(rollRadians: Double) -> UInt16 {
        guard rollRadians.isFinite else { return 0 }

        let degrees = rollRadians * 180.0 / .pi
        let wrapped = ((degrees.truncatingRemainder(dividingBy: 360.0)) + 360.0)
            .truncatingRemainder(dividingBy: 360.0)
        let rounded = Int(wrapped.rounded())
        return UInt16(rounded == 360 ? 0 : rounded)
    }

    func serialize() -> Data? {
        guard isValid else { return nil }

        var data = Data()
        data.reserveCapacity(Self.payloadSize)
        data.appendBE(flags.rawValue)
        data.appendBE(x)
        data.appendBE(y)
        data.appendBE(pressure)
        data.appendBE(tiltX)
        data.appendBE(tiltY)
        data.appendBE(twist)
        return data
    }
}
