//
//  SessionControlMessages.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

enum PermissionChangeOutcome: String, Codable, Equatable, Sendable {
    case applied
    case approved
    case denied
    case timedOut
}

struct PermissionChangeRequest: Codable, Equatable, Sendable {
    // MARK: - Properties

    static let currentVersion: UInt8 = 1
    static let maximumPayloadSize = 1024

    let version: UInt8
    let requestID: UUID
    let requested: SessionCapabilities

    // MARK: - Initialization

    init(version: UInt8 = Self.currentVersion, requestID: UUID, requested: SessionCapabilities) {
        self.version = version
        self.requestID = requestID
        self.requested = requested
    }

    // MARK: - Methods

    static func deserialize(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        let decoded = try JSONDecoder().decode(Self.self, from: data)
        try decoded.validate()
        return decoded
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }

        try requested.validate()
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= Self.maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}

struct PermissionChangeResult: Codable, Equatable, Sendable {
    // MARK: - Properties

    static let currentVersion: UInt8 = 1
    static let maximumPayloadSize = 1024

    let version: UInt8
    let requestID: UUID
    let outcome: PermissionChangeOutcome
    let active: SessionCapabilities
    let savedGrant: SessionCapabilities

    // MARK: - Initialization

    init(
        version: UInt8 = Self.currentVersion, requestID: UUID, outcome: PermissionChangeOutcome,
        active: SessionCapabilities, savedGrant: SessionCapabilities
    ) {
        self.version = version
        self.requestID = requestID
        self.outcome = outcome
        self.active = active
        self.savedGrant = savedGrant
    }

    // MARK: - Methods

    static func deserialize(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        let decoded = try JSONDecoder().decode(Self.self, from: data)
        try decoded.validate()
        return decoded
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }

        try active.validate()
        try savedGrant.validate(allowEmpty: true)
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= Self.maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}

struct DisplayConfigurationRequest: Codable, Equatable, Sendable {
    // MARK: - Properties

    static let currentVersion: UInt8 = 1
    static let maximumPayloadSize = 1024

    let version: UInt8
    let pointWidth: UInt16
    let pointHeight: UInt16
    let scale: DisplayScale
    let frameRate: FrameRatePreference
    let bitrate: BitratePreference
    let supportedCodecs: [VideoCodec]?

    // MARK: - Initialization

    init(
        version: UInt8 = Self.currentVersion, pointWidth: UInt16, pointHeight: UInt16,
        scale: DisplayScale, frameRate: FrameRatePreference, bitrate: BitratePreference,
        supportedCodecs: [VideoCodec]? = nil
    ) {
        self.version = version
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
        self.scale = scale
        self.frameRate = frameRate
        self.bitrate = bitrate
        self.supportedCodecs = supportedCodecs
    }

    // MARK: - Methods

    static func deserialize(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        let decoded = try JSONDecoder().decode(Self.self, from: data)
        try decoded.validate()
        return decoded
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }

        guard pointWidth > 0, pointHeight > 0 else {
            throw SessionAuthorizationError.invalidMessage
        }

        if case .fixed(let megabitsPerSecond) = bitrate {
            guard megabitsPerSecond > 0 else { throw SessionAuthorizationError.invalidMessage }
        }

        if let supportedCodecs {
            guard !supportedCodecs.isEmpty, supportedCodecs.count <= 8 else {
                throw SessionAuthorizationError.invalidMessage
            }
        }
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= Self.maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}

struct DisplayConfigurationApplied: Codable, Equatable, Sendable {
    // MARK: - Properties

    static let currentVersion: UInt8 = 1
    static let maximumPayloadSize = 1024

    let version: UInt8
    let mode: DisplayMode
    let frameRate: FrameRatePreference
    let maximumBitRate: Int
    let codec: VideoCodec?

    // MARK: - Initialization

    init(
        version: UInt8 = Self.currentVersion, mode: DisplayMode, frameRate: FrameRatePreference,
        maximumBitRate: Int, codec: VideoCodec? = nil
    ) {
        self.version = version
        self.mode = mode
        self.frameRate = frameRate
        self.maximumBitRate = maximumBitRate
        self.codec = codec
    }

    // MARK: - Methods

    static func deserialize(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        let decoded = try JSONDecoder().decode(Self.self, from: data)
        try decoded.validate()
        return decoded
    }

    func validate() throws {
        guard version == Self.currentVersion else {
            throw SessionAuthorizationError.unsupportedVersion
        }

        guard mode.pixelWidth > 0, mode.pixelHeight > 0, maximumBitRate > 0 else {
            throw SessionAuthorizationError.invalidMessage
        }
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= Self.maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}
