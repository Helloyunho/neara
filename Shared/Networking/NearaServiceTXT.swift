//
//  NearaServiceTXT.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation
import Network

struct NearaServiceTXT: Equatable, Sendable {
    // MARK: - Private Methods

    private static func normalizedPrefixHex(_ string: String) -> String? {
        let expectedCharCount = fingerprintPrefixByteCount * 2

        guard string.count == expectedCharCount else { return nil }

        var normalized = ""
        normalized.reserveCapacity(expectedCharCount)

        for scalar in string.unicodeScalars {
            switch scalar.value {
            case 48...57, 97...102: normalized.unicodeScalars.append(scalar)

            case 65...70:
                guard let lower = UnicodeScalar(scalar.value + 32) else { return nil }

                normalized.unicodeScalars.append(lower)

            default: return nil
            }
        }

        return normalized
    }

    // MARK: - Properties

    static let serviceType = "_neara._udp"
    static let fingerprintPrefixByteCount = 8
    static let fingerprintKey = "fp"
    static let protocolVersionKey = "v"
    static let doorbellPortKey = "d"

    let fingerprintPrefixHex: String
    let protocolVersion: UInt8
    let doorbellPort: UInt16?

    var dictionary: [String: String] {
        var result = [
            Self.fingerprintKey: fingerprintPrefixHex,
            Self.protocolVersionKey: String(protocolVersion),
        ]

        if let doorbellPort { result[Self.doorbellPortKey] = String(doorbellPort) }

        return result
    }

    var txtRecord: NWTXTRecord { NWTXTRecord(dictionary) }

    // MARK: - Initialization

    init?(
        fingerprint: Data, protocolVersion: UInt8 = StreamMessage.protocolVersion,
        doorbellPort: UInt16? = nil
    ) {
        guard fingerprint.count >= Self.fingerprintPrefixByteCount else { return nil }

        if let doorbellPort, doorbellPort == 0 { return nil }

        let prefix = fingerprint.prefix(Self.fingerprintPrefixByteCount)

        self.fingerprintPrefixHex = Self.hexString(for: prefix)
        self.protocolVersion = protocolVersion
        self.doorbellPort = doorbellPort
    }

    init?(dictionary: [String: String]) {
        guard let rawFP = dictionary[Self.fingerprintKey],
            let rawVersion = dictionary[Self.protocolVersionKey], let version = UInt8(rawVersion),
            let normalizedFP = Self.normalizedPrefixHex(rawFP)
        else { return nil }

        let parsedDoorbellPort: UInt16?
        if let rawDoorbellPort = dictionary[Self.doorbellPortKey] {
            guard let port = UInt16(rawDoorbellPort), port != 0 else { return nil }
            parsedDoorbellPort = port
        } else {
            parsedDoorbellPort = nil
        }

        self.fingerprintPrefixHex = normalizedFP
        self.protocolVersion = version
        self.doorbellPort = parsedDoorbellPort
    }

    init?(txtRecord: NWTXTRecord) { self.init(dictionary: txtRecord.dictionary) }

    // MARK: - Methods

    static func hexString(for data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    func matches(fingerprint: Data) -> Bool {
        guard fingerprint.count >= Self.fingerprintPrefixByteCount else { return false }

        let expected = Self.hexString(for: fingerprint.prefix(Self.fingerprintPrefixByteCount))

        return fingerprintPrefixHex == expected
    }
}
