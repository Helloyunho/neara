//
//  StreamFramer.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

enum StreamFramerError: Error, Equatable, Sendable {
    case invalidHeader
    case unsupportedProtocolVersion(peer: UInt8)
    case payloadTooLarge
    case invalidMessage
    case bufferOverflow
    case truncatedMessage
    case invalidPayloadLength
    case invalidFlags
}

final class StreamFramer {
    // MARK: - Private Properties

    private static let headerSize = StreamMessage.headerSize

    private let maxPayloadSize: Int
    private let maxBufferedSize: Int

    private var buffer = Data()

    // MARK: - Private Methods

    private func payloadLength(from header: Data) throws -> Int {
        var reader = BinaryReader(data: header)

        guard reader.readBE(UInt32.self) == StreamMessage.magic,
            let version = reader.readBE(UInt8.self)
        else { throw StreamFramerError.invalidHeader }

        guard version == StreamMessage.protocolVersion else {
            throw StreamFramerError.unsupportedProtocolVersion(peer: version)
        }

        guard let rawType = reader.readBE(UInt8.self), let type = MessageType(rawValue: rawType),
            let rawFlags = reader.readBE(UInt16.self),
            reader.readBE(UInt32.self) != nil, reader.readBE(UInt64.self) != nil,
            let payloadLen = reader.readBE(UInt32.self)
        else { throw StreamFramerError.invalidHeader }

        let flags = MessageFlags(rawValue: rawFlags)
        guard flags.isValid(for: type) else { throw StreamFramerError.invalidFlags }

        let payloadSize = Int(payloadLen)
        guard payloadSize <= maxPayloadSize else { throw StreamFramerError.payloadTooLarge }

        // Control-message limits.

        switch type {
        case .pairingFinalize, .pairingFinalizeAck, .reconnectRequest, .reconnectAck,
            .sessionRequest, .sessionGrant, .sessionDenied, .sessionEnd, .sessionEndAck,
            .sessionGrantAck, .sessionReady:
            guard payloadSize > 0, payloadSize <= 4096 else {
                throw StreamFramerError.invalidPayloadLength
            }

        case .diagnostic:
            guard payloadSize <= 4096 else { throw StreamFramerError.invalidPayloadLength }

        default: break
        }

        // Session-specific payload limits.

        if let policy = SessionMessagePolicy.policy(for: type) {
            let minimumSize = SessionPayload.headerSize + policy.minimumPayloadSize
            let maximumSize = SessionPayload.headerSize + policy.maximumPayloadSize

            guard payloadSize >= minimumSize, payloadSize <= maximumSize else {
                throw StreamFramerError.invalidPayloadLength
            }
        }

        return payloadSize
    }

    // MARK: - Initialization

    init(maxPayloadSize: Int = 16 * 1024 * 1024) {
        self.maxPayloadSize = maxPayloadSize
        self.maxBufferedSize = Self.headerSize + maxPayloadSize + min(maxPayloadSize, 65_536)
    }

    // MARK: - Methods

    static func decodeSingle(_ data: Data) throws -> StreamMessage {
        guard data.count >= Self.headerSize else { throw StreamFramerError.truncatedMessage }

        let payloadSize = try Self().payloadLength(from: data)

        guard data.count == Self.headerSize + payloadSize else {
            throw data.count < Self.headerSize + payloadSize
                ? StreamFramerError.truncatedMessage : StreamFramerError.invalidPayloadLength
        }

        guard let message = StreamMessage.deserialize(data) else {
            throw StreamFramerError.invalidMessage
        }

        return message
    }

    func feed(_ data: Data) throws -> [StreamMessage] {
        guard data.count <= maxBufferedSize - buffer.count else {
            throw StreamFramerError.bufferOverflow
        }

        buffer.append(data)

        var messages: [StreamMessage] = []

        while buffer.count >= Self.headerSize {
            let header = Data(buffer.prefix(Self.headerSize))
            let payloadSize = try payloadLength(from: header)
            let messageSize = Self.headerSize + payloadSize

            // A partial message is not an error.
            // Wait for the next receive chunk.

            guard buffer.count >= messageSize else { break }

            let message = Data(buffer.prefix(messageSize))
            guard let msg = StreamMessage.deserialize(message) else {
                throw StreamFramerError.invalidMessage
            }

            messages.append(msg)

            buffer.removeFirst(messageSize)
        }

        return messages
    }

    func finish() throws { guard buffer.isEmpty else { throw StreamFramerError.truncatedMessage } }
}
