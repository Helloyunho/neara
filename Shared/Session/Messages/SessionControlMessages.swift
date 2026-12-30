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
    nonisolated static let maximumPayloadSize = 1024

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
    nonisolated static let maximumPayloadSize = 1024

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
    nonisolated static let maximumPayloadSize = 1024

    let version: UInt8
    let pointWidth: UInt16
    let pointHeight: UInt16
    let scale: DisplayScale
    let frameRate: FrameRatePreference
    let bitrate: BitratePreference
    let supportedCodecs: [VideoCodec]?

    /// What the session shows. Absent from older iPads, which always get a
    /// display of their own.
    let source: DisplaySource?

    /// Which of the Mac's screens to mirror; the main one when absent or gone.
    let mirrorDisplayID: UInt32?

    /// Whether the client wants HDR output when the Mac screen supports it.
    let supportsHDR: Bool?

    /// Whether to dim the mirrored Mac display while streaming.
    let dimMirroredDisplay: Bool?

    // MARK: - Initialization

    init(
        version: UInt8 = Self.currentVersion, pointWidth: UInt16, pointHeight: UInt16,
        scale: DisplayScale, frameRate: FrameRatePreference, bitrate: BitratePreference,
        supportedCodecs: [VideoCodec]? = nil, source: DisplaySource? = nil,
        mirrorDisplayID: UInt32? = nil, supportsHDR: Bool? = nil, dimMirroredDisplay: Bool? = nil
    ) {
        self.source = source
        self.mirrorDisplayID = mirrorDisplayID
        self.supportsHDR = supportsHDR
        self.dimMirroredDisplay = dimMirroredDisplay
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
    nonisolated static let maximumPayloadSize = 1024

    let version: UInt8
    let mode: DisplayMode
    let frameRate: FrameRatePreference
    let maximumBitRate: Int
    let codec: VideoCodec?

    /// What the Mac is actually showing; a session keeps the source it started with.
    let source: DisplaySource?

    /// The screen being mirrored, and the ones that could be.
    let mirroredDisplayID: UInt32?
    let mirrorDisplays: [MirrorDisplay]?

    /// Whether the active video stream is encoded in BT.2020 PQ HDR.
    let isHDR: Bool?

    /// Whether the mirrored Mac display is currently dimmed for privacy.
    let isMirroredDisplayDimmed: Bool?

    // MARK: - Initialization

    init(
        version: UInt8 = Self.currentVersion, mode: DisplayMode, frameRate: FrameRatePreference,
        maximumBitRate: Int, codec: VideoCodec? = nil, source: DisplaySource? = nil,
        mirroredDisplayID: UInt32? = nil, mirrorDisplays: [MirrorDisplay]? = nil,
        isHDR: Bool? = nil, isMirroredDisplayDimmed: Bool? = nil
    ) {
        self.source = source
        self.mirroredDisplayID = mirroredDisplayID
        self.mirrorDisplays = mirrorDisplays
        self.isHDR = isHDR
        self.isMirroredDisplayDimmed = isMirroredDisplayDimmed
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

        guard mode.pixelWidth > 0, mode.pixelHeight > 0, maximumBitRate > 0,
            (mirrorDisplays?.count ?? 0) <= MirrorDisplay.maximumCount
        else { throw SessionAuthorizationError.invalidMessage }
    }

    func serialize() throws -> Data {
        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= Self.maximumPayloadSize else {
            throw SessionAuthorizationError.invalidMessage
        }

        return data
    }
}
