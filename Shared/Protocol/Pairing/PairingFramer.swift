//
//  PairingFramer.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

enum PairingFramerError: Error {
    case invalidHeader
    case payloadTooLarge
    case invalidMessage
    case bufferOverflow
    case truncatedMessage
}

final class PairingFramer {
    // MARK: - Private Properties
    private let headerSize = PairingMessage.headerSize
    private let maxPayloadSize = PairingMessage.maxPayloadSize
    private let maxBufferedSize = PairingMessage.headerSize + PairingMessage.maxPayloadSize + 4096
    private var buffer = Data()

    // MARK: - Private Methods

    private func payloadLength(from header: Data) throws -> Int {
        var reader = BinaryReader(data: header)

        guard reader.readBE(UInt16.self) == PairingMessage.magic,
            reader.readBE(UInt8.self) == PairingMessage.version,
            let rawType = reader.readBE(UInt8.self),
            PairingMessageType(rawValue: rawType) != nil,
            let payloadLength = reader.readBE(UInt32.self)
        else { throw PairingFramerError.invalidHeader }

        let size = Int(payloadLength)
        guard size > 0 else { throw PairingFramerError.invalidMessage }
        guard size <= maxPayloadSize else { throw PairingFramerError.payloadTooLarge }

        return size
    }

    // MARK: - Properties

    var isEmpty: Bool { buffer.isEmpty }

    // MARK: - Methods

    func feed(_ data: Data) throws -> [PairingMessage] {
        guard data.count <= maxBufferedSize - buffer.count else {
            throw PairingFramerError.bufferOverflow
        }

        buffer.append(data)

        var messages: [PairingMessage] = []

        while buffer.count >= headerSize {
            let header = Data(buffer.prefix(headerSize))
            let payloadSize = try payloadLength(from: header)
            let messageSize = headerSize + payloadSize

            guard buffer.count >= messageSize else { break }

            let message = Data(buffer.prefix(messageSize))
            guard let decoded = PairingMessage.deserialize(message) else {
                throw PairingFramerError.invalidMessage
            }

            messages.append(decoded)
            buffer.removeFirst(messageSize)
        }

        return messages
    }

    func finish() throws { guard buffer.isEmpty else { throw PairingFramerError.truncatedMessage } }
}
