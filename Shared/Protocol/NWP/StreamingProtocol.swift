//
//  StreamingProtocol.swift
//  neara
//
//  Created by Helloyunho on 11/29/26.
//

import Foundation

nonisolated enum MessageType: UInt8, Sendable {
    case videoConfiguration = 0x01
    case videoFrame = 0x02
    case touchInput = 0x03
    case requestKeyframe = 0x04
    case keyboardInput = 0x05
    case audioConfiguration = 0x06
    case audioFrame = 0x07
    case latencyProbe = 0x08
    case latencyProbeReply = 0x09
    case stylusInput = 0x0A
    case mouseInput = 0x0B
    case videoFeedback = 0x0C
    case diagnostic = 0x7F
    case pairingFinalize = 0x10
    case pairingFinalizeAck = 0x11
    case reconnectRequest = 0x12
    case reconnectAck = 0x13
    case sessionRequest = 0x20
    case sessionGrant = 0x21
    case sessionDenied = 0x22
    case sessionEnd = 0x23
    case sessionEndAck = 0x24
    case sessionGrantAck = 0x25
    case sessionReady = 0x26
    case permissionChangeRequest = 0x27
    case permissionChangeResult = 0x28
    case displayConfigurationRequest = 0x29
    case displayConfigurationApplied = 0x2A
    case macUnlockStatus = 0x2B
    case macUnlockChallengeRequest = 0x2C
    case macUnlockChallenge = 0x2D
    case macUnlockProof = 0x2E
    case macUnlockResult = 0x2F
    case microphoneConfiguration = 0x30
    case microphoneFrame = 0x31
    case gamepadInput = 0x32
    case gamepadRumble = 0x33
    case clientClipboard = 0x34
    case hostClipboard = 0x35
    case fileOffer = 0x36
    case fileStatus = 0x37
    case fileChunk = 0x38
    case fileCancel = 0x39
    case videoPause = 0x3A
    case hostFileOffer = 0x3B
    case clientFileStatus = 0x3C
    case hostFileChunk = 0x3D
    case hostFileCancel = 0x3E
}

nonisolated struct MessageFlags: OptionSet, Sendable {
    static let keyframe = Self(rawValue: 1 << 0)
    /// A predicted frame that references only frames the iPad confirmed
    /// it decoded, so decoding can resume from it without a keyframe.
    static let recoveryPoint = Self(rawValue: 1 << 1)

    let rawValue: UInt16
}

nonisolated struct StreamMessage: Equatable, Sendable {
    // MARK: - Properties

    nonisolated static let magic: UInt32 = 0x5244_5043  // RDPC
    nonisolated static let protocolVersion: UInt8 = 7
    nonisolated static let headerSize = 24
    nonisolated static let receiveChunkSize = 65_536

    let type: MessageType
    let flags: MessageFlags
    let sequenceNumber: UInt32
    let timestamp: UInt64
    let payload: Data

    // MARK: - Methods

    static func control(_ type: MessageType, payload: Data = Data()) -> StreamMessage {
        StreamMessage(type: type, flags: [], sequenceNumber: 0, timestamp: 0, payload: payload)
    }

    nonisolated static func messageType(ofSerialized data: Data) -> MessageType? {
        guard data.count >= Self.headerSize else { return nil }

        return MessageType(rawValue: data[data.startIndex + 5])
    }

    static func deserialize(_ data: Data) -> Self? {
        var reader = BinaryReader(data: data)

        guard let magic = reader.readBE(UInt32.self), magic == Self.magic,
            let version = reader.readBE(UInt8.self), version == Self.protocolVersion,
            let rawType = reader.readBE(UInt8.self), let type = MessageType(rawValue: rawType),
            let rawFlags = reader.readBE(UInt16.self), let seqNumber = reader.readBE(UInt32.self),
            let timestamp = reader.readBE(UInt64.self),
            let payloadSize = reader.readBE(UInt32.self),
            let payload = reader.readBytes(Int(payloadSize))
        else { return nil }

        return .init(
            type: type, flags: MessageFlags(rawValue: rawFlags), sequenceNumber: seqNumber,
            timestamp: timestamp, payload: payload)
    }

    func serialize() -> Data {
        var result = Data()
        result.appendBE(Self.magic)
        result.appendBE(Self.protocolVersion)
        result.appendBE(type.rawValue)
        result.appendBE(flags.rawValue)
        result.appendBE(sequenceNumber)
        result.appendBE(timestamp)
        result.appendBE(UInt32(payload.count))
        result.append(payload)

        return result
    }
}

nonisolated enum VideoCodec: UInt8, Codable, CaseIterable, Equatable, Sendable {
    case h264 = 1
    case hevc = 2
    case hevc10Bit = 3
    case hevc42210 = 4
}

nonisolated struct VideoConfiguration: Equatable {
    let codec: VideoCodec
    let nalLengthSize: UInt8
    let parameterSets: [Data]

    static func deserialize(_ data: Data) -> Self? {
        var reader = BinaryReader(data: data)

        guard let rawCodec = reader.readBE(UInt8.self), let codec = VideoCodec(rawValue: rawCodec),
            let nalSize = reader.readBE(UInt8.self), let paramSetSize = reader.readBE(UInt8.self)
        else { return nil }

        var paramSets = [Data]()

        for _ in 0..<paramSetSize {
            guard let size = reader.readBE(UInt16.self), let data = reader.readBytes(Int(size))
            else { return nil }

            paramSets.append(data)
        }

        return .init(codec: codec, nalLengthSize: nalSize, parameterSets: paramSets)
    }

    func serialize() -> Data {
        var result = Data()
        result.appendBE(codec.rawValue)
        result.appendBE(nalLengthSize)
        result.appendBE(UInt8(parameterSets.count))
        for parameterSet in parameterSets {
            result.appendBE(UInt16(parameterSet.count))
            result.append(parameterSet)
        }

        return result
    }
}

nonisolated extension MessageFlags {
    func isValid(for type: MessageType) -> Bool {
        let allowed: MessageFlags

        switch type {
        case .videoFrame: allowed = [.keyframe, .recoveryPoint]

        default: allowed = []
        }

        return rawValue & ~allowed.rawValue == 0
    }
}
