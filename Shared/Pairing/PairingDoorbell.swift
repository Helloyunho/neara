//
//  PairingDoorbell.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

nonisolated enum PairingDoorbellError: Error, Equatable, Sendable {
    case unsupportedVersion
    case invalidDeviceName
    case payloadTooLarge
    case invalidMessage
    case invalidEndpoint
    case timedOut
    case connectionFailed(String)
}

nonisolated enum PairingDoorbellOutcome: String, Codable, Equatable, Sendable {
    case accepted
    case busy
    case screenLocked
    case rateLimited
}

private nonisolated protocol PairingDoorbellPayload: Codable {
    static var maximumPayloadSize: Int { get }
    func validate() throws
}

nonisolated extension PairingDoorbellPayload {
    static func deserializePayload(_ data: Data) throws -> Self {
        guard !data.isEmpty else { throw PairingDoorbellError.invalidMessage }

        guard data.count <= maximumPayloadSize else { throw PairingDoorbellError.payloadTooLarge }

        let decoded: Self
        do { decoded = try JSONDecoder().decode(Self.self, from: data) } catch {
            throw PairingDoorbellError.invalidMessage
        }

        try decoded.validate()

        return decoded
    }

    func serializePayload() throws -> Data {
        try validate()

        let data = try JSONEncoder().encode(self)

        guard !data.isEmpty, data.count <= Self.maximumPayloadSize else {
            throw PairingDoorbellError.payloadTooLarge
        }

        return data
    }
}

nonisolated struct PairingDoorbellRequest: Codable, Equatable, Sendable, PairingDoorbellPayload {

    private static func isDisallowedNameScalar(_ scalar: UnicodeScalar) -> Bool {
        if CharacterSet.controlCharacters.contains(scalar) { return true }
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
            return true
        default:
            return false
        }
    }

    static let currentVersion: UInt8 = 1
    static let maximumPayloadSize = 512
    static let maximumDeviceNameUTF8Bytes = 64

    let version: UInt8
    let deviceName: String

    init(version: UInt8 = Self.currentVersion, deviceName: String) {
        self.version = version
        self.deviceName = deviceName
    }

    static func deserialize(_ data: Data) throws -> Self { try deserializePayload(data) }

    func validate() throws {
        guard version == Self.currentVersion else { throw PairingDoorbellError.unsupportedVersion }

        let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty, deviceName.utf8.count <= Self.maximumDeviceNameUTF8Bytes,
            !deviceName.unicodeScalars.contains(where: { Self.isDisallowedNameScalar($0) })
        else { throw PairingDoorbellError.invalidDeviceName }
    }

    func serialize() throws -> Data { try serializePayload() }
}

nonisolated struct PairingDoorbellReply: Codable, Equatable, Sendable, PairingDoorbellPayload {
    static let currentVersion: UInt8 = 1
    static let maximumPayloadSize = 512

    let version: UInt8
    let outcome: PairingDoorbellOutcome

    init(version: UInt8 = Self.currentVersion, outcome: PairingDoorbellOutcome) {
        self.version = version
        self.outcome = outcome
    }

    static func deserialize(_ data: Data) throws -> Self { try deserializePayload(data) }

    func validate() throws {
        guard version == Self.currentVersion else { throw PairingDoorbellError.unsupportedVersion }
    }

    func serialize() throws -> Data { try serializePayload() }
}

nonisolated struct PairingDoorbellLimiter: Equatable, Sendable {
    // MARK: - Private Properties

    private static let maximumTrackedSources = 64

    private var admittedTimestamps: [ContinuousClock.Instant] = []
    private var perSourceTimestamps: [String: [ContinuousClock.Instant]] = [:]

    // MARK: - Properties

    let minimumInterval: Duration
    let maximumPerHour: Int
    let maximumPerSourcePerHour: Int

    // MARK: - Initialization

    init(
        minimumInterval: Duration = .seconds(10),
        maximumPerHour: Int = 20,
        maximumPerSourcePerHour: Int? = nil
    ) {
        self.minimumInterval = minimumInterval
        self.maximumPerHour = maximumPerHour
        self.maximumPerSourcePerHour = maximumPerSourcePerHour ?? maximumPerHour
    }

    // MARK: - Methods

    mutating func admit(now: ContinuousClock.Instant) -> Bool {
        admit(source: "default", now: now)
    }

    mutating func admit(source: String, now: ContinuousClock.Instant) -> Bool {
        guard maximumPerHour > 0, maximumPerSourcePerHour > 0 else { return false }

        let windowStart = now.advanced(by: .seconds(-3600))
        admittedTimestamps.removeAll { $0 <= windowStart }

        for key in Array(perSourceTimestamps.keys) {
            perSourceTimestamps[key]?.removeAll { $0 <= windowStart }
            if perSourceTimestamps[key]?.isEmpty == true {
                perSourceTimestamps.removeValue(forKey: key)
            }
        }

        guard admittedTimestamps.count < maximumPerHour else { return false }

        var sourceHistory = perSourceTimestamps[source] ?? []
        if sourceHistory.isEmpty, perSourceTimestamps.count >= Self.maximumTrackedSources {
            return false
        }

        guard sourceHistory.count < maximumPerSourcePerHour else { return false }

        if let last = sourceHistory.last, last.duration(to: now) < minimumInterval {
            return false
        }

        sourceHistory.append(now)
        perSourceTimestamps[source] = sourceHistory
        admittedTimestamps.append(now)
        return true
    }
}
