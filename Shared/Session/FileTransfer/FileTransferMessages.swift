//
//  FileTransferMessages.swift
//  neara
//
//  Created by Helloyunho on 12/20/26.
//

import Foundation

nonisolated enum FileTransferLimits {
    static let maximumFileSize: UInt64 = 4 << 30
    static let chunkSize = 48 * 1024

    /// How much the iPad may have sent but not yet had acknowledged. It keeps
    /// the shared control stream from stalling input and probes behind a file.
    static let windowSize = 512 * 1024
}

/// iPad to Mac: a file is about to be sent.
nonisolated struct FileOffer: BoundedJSONMessage, Equatable, Sendable {
    static let currentVersion: UInt8 = 1
    static let maximumPayloadSize = 1024

    let version: UInt8
    let transferID: UUID
    let name: String
    let size: UInt64

    init(
        version: UInt8 = Self.currentVersion, transferID: UUID = UUID(), name: String, size: UInt64
    ) {
        self.version = version
        self.transferID = transferID
        self.name = name
        self.size = size
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }

        guard !name.isEmpty, name.utf8.count <= SafeFileName.maximumByteCount,
            size <= FileTransferLimits.maximumFileSize
        else { throw SessionAuthorizationError.invalidMessage }
    }
}

nonisolated enum FileTransferState: String, Codable, Equatable, Sendable {
    /// The Mac will take the file; the iPad may start sending.
    case accepted

    /// Bytes received so far.
    case progress

    case completed

    /// Another file is already arriving.
    case busy

    /// No room on the Mac, or over the size limit.
    case tooLarge

    case failed
}

/// Mac to iPad: how a transfer is going.
nonisolated struct FileStatus: BoundedJSONMessage, Equatable, Sendable {
    static let currentVersion: UInt8 = 1
    static let maximumPayloadSize = 256

    let version: UInt8
    let transferID: UUID
    let state: FileTransferState
    let receivedBytes: UInt64

    init(
        version: UInt8 = Self.currentVersion, transferID: UUID, state: FileTransferState,
        receivedBytes: UInt64 = 0
    ) {
        self.version = version
        self.transferID = transferID
        self.state = state
        self.receivedBytes = receivedBytes
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }
    }
}

/// iPad to Mac: stop and discard what arrived.
nonisolated struct FileCancel: BoundedJSONMessage, Equatable, Sendable {
    static let currentVersion: UInt8 = 1
    static let maximumPayloadSize = 128

    let version: UInt8
    let transferID: UUID

    init(version: UInt8 = Self.currentVersion, transferID: UUID) {
        self.version = version
        self.transferID = transferID
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }
    }
}

/// iPad to Mac: the next piece of a file, in order.
nonisolated struct FileChunk: Equatable, Sendable {
    static let headerSize = 24
    static let maximumPayloadSize = headerSize + FileTransferLimits.chunkSize

    let transferID: UUID
    let offset: UInt64
    let data: Data

    func serialize() -> Data {
        var result = Data()
        result.append(contentsOf: withUnsafeBytes(of: transferID.uuid) { Array($0) })
        result.appendBE(offset)
        result.append(data)

        return result
    }

    static func deserialize(_ payload: Data) -> FileChunk? {
        var reader = BinaryReader(data: payload)

        guard payload.count > headerSize, payload.count <= maximumPayloadSize,
            let idBytes = reader.readBytes(16), let offset = reader.readBE(UInt64.self),
            let data = reader.readBytes(reader.remaining)
        else { return nil }

        let id = idBytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }

        return FileChunk(transferID: id, offset: offset, data: data)
    }
}

/// Turns a name sent by another device into one that is safe to create on
/// this Mac: no folders, no hidden files, no control characters.
nonisolated enum SafeFileName {
    static let maximumByteCount = 255

    static func sanitize(_ name: String) -> String? {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)

        var cleaned = String(
            name.unicodeScalars.map { forbidden.contains($0) ? "_" : Character($0) })

        cleaned = cleaned.trimmingCharacters(in: .whitespaces)

        while cleaned.hasPrefix(".") { cleaned.removeFirst() }

        // Keep room for a " 2" suffix and the extension of a long name.
        while cleaned.utf8.count > maximumByteCount - 8 { cleaned.removeLast() }

        return cleaned.isEmpty ? nil : cleaned
    }
}
