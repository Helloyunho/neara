//
//  MouseInput.swift
//  neara
//
//  Created by Helloyunho on 12/6/26.
//

import CoreGraphics
import Foundation

nonisolated struct MouseFlags: OptionSet, Equatable, Sendable {
    static let leftButton = Self(rawValue: 1 << 0)
    static let rightButton = Self(rawValue: 1 << 1)
    static let middleButton = Self(rawValue: 1 << 2)
    static let scrollContinuous = Self(rawValue: 1 << 3)
    static let hasScroll = Self(rawValue: 1 << 4)
    static let allButtons: MouseFlags = [.leftButton, .rightButton, .middleButton]

    static let allValid: MouseFlags = [
        .leftButton, .rightButton, .middleButton, .scrollContinuous, .hasScroll,
    ]

    let rawValue: UInt8
}

nonisolated struct MouseInput: Equatable, Sendable {
    // MARK: - Properties

    static let payloadSize = 9

    static let released = MouseInput(flags: [], x: 0, y: 0, scrollX: 0, scrollY: 0)

    let flags: MouseFlags
    let x: UInt16
    let y: UInt16
    let scrollX: Int16
    let scrollY: Int16

    var isValid: Bool {
        return (flags.rawValue & ~MouseFlags.allValid.rawValue) == 0
            && x <= TouchInput.maxCoordinate && y <= TouchInput.maxCoordinate
            && (flags.contains(.hasScroll) || (scrollX == 0 && scrollY == 0))
            && (!flags.contains(.scrollContinuous) || flags.contains(.hasScroll))
    }

    // MARK: - Methods

    static func deserialize(_ data: Data) -> Self? {
        guard data.count == payloadSize else { return nil }

        var reader = BinaryReader(data: data)
        guard let rawFlags = reader.readBE(UInt8.self), let x = reader.readBE(UInt16.self),
            let y = reader.readBE(UInt16.self), let scrollX = reader.readBE(Int16.self),
            let scrollY = reader.readBE(Int16.self)
        else { return nil }

        let input = MouseInput(
            flags: MouseFlags(rawValue: rawFlags), x: x, y: y, scrollX: scrollX, scrollY: scrollY)
        return input.isValid ? input : nil
    }

    static func clampScrollDelta(_ delta: Double) -> Int16 {
        guard delta.isFinite else { return 0 }

        let rounded = delta.rounded()
        let clamped = min(max(rounded, Double(Int16.min)), Double(Int16.max))
        return Int16(clamped)
    }

    func serialize() -> Data? {
        guard isValid else { return nil }

        var data = Data()
        data.reserveCapacity(Self.payloadSize)
        data.appendBE(flags.rawValue)
        data.appendBE(x)
        data.appendBE(y)
        data.appendBE(scrollX)
        data.appendBE(scrollY)
        return data
    }
}
