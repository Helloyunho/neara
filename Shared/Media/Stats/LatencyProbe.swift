//
//  LatencyProbe.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

nonisolated struct LatencyProbe: Equatable, Sendable {

    static let payloadSize = 8

    let clientMicros: UInt64

    static func deserialize(_ data: Data) -> Self? {
        guard data.count == payloadSize else { return nil }

        var reader = BinaryReader(data: data)

        guard let clientMicros = reader.readBE(UInt64.self), reader.remaining == 0 else {
            return nil
        }

        return Self(clientMicros: clientMicros)
    }

    func serialize() -> Data {
        var result = Data()
        result.appendBE(clientMicros)
        return result
    }
}

nonisolated struct LatencyProbeReply: Equatable, Sendable {
    static let payloadSize = 16

    let clientMicros: UInt64
    let hostCaptureMicros: UInt64

    static func deserialize(_ data: Data) -> Self? {
        guard data.count == payloadSize else { return nil }

        var reader = BinaryReader(data: data)

        guard let clientMicros = reader.readBE(UInt64.self),
            let hostCaptureMicros = reader.readBE(UInt64.self), reader.remaining == 0
        else { return nil }

        return Self(clientMicros: clientMicros, hostCaptureMicros: hostCaptureMicros)
    }

    func serialize() -> Data {
        var result = Data()
        result.appendBE(clientMicros)
        result.appendBE(hostCaptureMicros)
        return result
    }
}
