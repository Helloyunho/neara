//
//  KeyboardInput.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

struct KeyboardInput: Equatable, Sendable {
    // MARK: - Properties

    static let maximumKeys = 32
    static let fnFlag: UInt8 = 0x01
    static let minimumPayloadSize = 3  // flags + modifiers + count
    static let maximumPayloadSize = 3 + maximumKeys

    static let released = KeyboardInput(modifiers: 0, keys: [])

    let modifiers: UInt8
    let keys: Set<UInt8>
    let fnPressed: Bool

    var isValid: Bool {
        keys.count <= Self.maximumKeys && keys.allSatisfy { Self.isSupportedUsage($0) }
    }

    var isReleased: Bool { modifiers == 0 && keys.isEmpty && !fnPressed }

    // MARK: - Initialization

    init(modifiers: UInt8, keys: Set<UInt8>, fnPressed: Bool = false) {
        self.modifiers = modifiers
        self.keys = keys
        self.fnPressed = fnPressed
    }

    // MARK: - Methods

    static func isSupportedUsage(_ usage: UInt8) -> Bool { (0x04...0x65).contains(usage) }

    static func deserialize(_ data: Data) -> KeyboardInput? {
        guard data.count >= minimumPayloadSize, data.count <= maximumPayloadSize else { return nil }

        let bytes = Array(data)

        let flags = bytes[0]
        guard flags & ~fnFlag == 0 else { return nil }

        let modifiers = bytes[1]
        let count = Int(bytes[2])

        guard count <= maximumKeys, bytes.count == 3 + count else { return nil }

        let usages = Array(bytes.dropFirst(3))

        guard usages.allSatisfy({ isSupportedUsage($0) }) else { return nil }

        // Enforce canonical encoding:
        // ascending order, no duplicate usages.
        for (previous, next) in zip(usages, usages.dropFirst()) {
            guard previous < next else { return nil }
        }

        return KeyboardInput(
            modifiers: modifiers, keys: Set(usages), fnPressed: flags & fnFlag != 0)
    }

    func serialize() -> Data? {
        guard isValid else { return nil }

        let flags: UInt8 = fnPressed ? Self.fnFlag : 0
        var data = Data([flags, modifiers, UInt8(keys.count)])

        data.append(contentsOf: keys.sorted())

        return data
    }
}
