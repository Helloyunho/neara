//
//  PairingMessage.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

enum PairingMessageType: UInt8 {
    case request = 1
    case response = 2
}

struct PairingMessage {
    // MARK: - Properties

    static let magic: UInt16 = 0x4E50  // NP
    static let version: UInt8 = 1
    static let headerSize = 8
    static let maxPayloadSize = 4096

    let type: PairingMessageType
    let payload: Data

    // MARK: - Methods

    static func deserialize(_ data: Data) -> Self? {
        guard data.count >= Self.headerSize, data.count <= Self.headerSize + Self.maxPayloadSize
        else { return nil }

        var reader = BinaryReader(data: data)

        guard let magic = reader.readBE(UInt16.self), magic == Self.magic,
            let version = reader.readBE(UInt8.self), version == Self.version,
            let rawType = reader.readBE(UInt8.self),
            let type = PairingMessageType(rawValue: rawType),
            let payloadSize = reader.readBE(UInt32.self),
            payloadSize > 0, payloadSize <= UInt32(Self.maxPayloadSize),
            data.count == Self.headerSize + Int(payloadSize),
            let payload = reader.readBytes(Int(payloadSize))
        else { return nil }

        return Self(type: type, payload: payload)
    }

    func serialize() -> Data? {
        guard payload.count <= Self.maxPayloadSize, !payload.isEmpty else { return nil }

        var data = Data()

        data.appendBE(Self.magic)
        data.append(Self.version)
        data.append(type.rawValue)
        data.appendBE(UInt32(payload.count))
        data.append(payload)

        return data
    }
}
