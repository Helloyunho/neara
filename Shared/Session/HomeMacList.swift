//
//  HomeMacList.swift
//  neara
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation

nonisolated enum ManualMacError: LocalizedError, Equatable, Sendable {
    case emptyHost
    case invalidHost
    case invalidPort

    var errorDescription: String? {
        switch self {
        case .emptyHost: return String(localized: "Enter a host name or IP address.")
        case .invalidHost:
            return String(localized: "Enter a valid host name or IP address without spaces.")
        case .invalidPort: return String(localized: "Enter a port between 1 and 65535.")
        }
    }
}

nonisolated struct ManualMac: Codable, Identifiable, Equatable, Sendable {
    // MARK: - Properties

    static let defaultPort: UInt16 = 42321

    let id: UUID
    var label: String
    var host: String
    var port: UInt16

    // MARK: - Initialization

    init(id: UUID = UUID(), label: String, host: String, port: UInt16 = Self.defaultPort) {
        self.id = id
        self.label = label
        self.host = host
        self.port = port
    }

    // MARK: - Methods

    static func validated(label: String, host: String, port: String) -> Result<
        ManualMac, ManualMacError
    > {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else { return .failure(.emptyHost) }
        guard trimmedHost.utf8.count <= 255,
            !trimmedHost.contains(where: { $0.isWhitespace || $0.isNewline })
        else { return .failure(.invalidHost) }

        let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPort: UInt16
        if trimmedPort.isEmpty {
            resolvedPort = defaultPort
        } else {
            guard let parsedPort = UInt16(trimmedPort), parsedPort >= 1 else {
                return .failure(.invalidPort)
            }
            resolvedPort = parsedPort
        }

        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = trimmedLabel.isEmpty ? trimmedHost : trimmedLabel

        return .success(
            ManualMac(id: UUID(), label: resolvedLabel, host: trimmedHost, port: resolvedPort))
    }
}

nonisolated struct NearbyMac: Equatable, Sendable {
    let serviceName: String
    let fingerprintPrefixHex: String
    let canRing: Bool
}

nonisolated struct HomeMacEntry: Identifiable, Equatable, Sendable {
    nonisolated enum Kind: Equatable, Sendable {
        case paired(fingerprint: Data)
        case nearbyUnpaired(serviceName: String)
        case manualUnpaired(id: UUID)
    }

    let id: String
    let name: String
    let kind: Kind
    let isNearby: Bool
    let addressText: String?
}

enum HomeMacList {
    // MARK: - Private Types

    private struct EndpointKey: Hashable {
        let host: String
        let port: UInt16

        init(host: String, port: UInt16) {
            self.host = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.port = port
        }
    }

    // MARK: - Private Methods

    private static func fingerprintPrefixHex(for fingerprint: Data) -> String? {
        guard fingerprint.count >= NearaServiceTXT.fingerprintPrefixByteCount else { return nil }

        return NearaServiceTXT.hexString(
            for: fingerprint.prefix(NearaServiceTXT.fingerprintPrefixByteCount))
    }

    private static func formatAddress(host: String, port: UInt16) -> String {
        port == ManualMac.defaultPort ? host : "\(host):\(port)"
    }

    // MARK: - Methods

    static func build(trusted: [TrustedDevice], nearby: [NearbyMac], manual: [ManualMac])
        -> [HomeMacEntry]
    {
        let nearbyPrefixes = Set(
            nearby.map { $0.fingerprintPrefixHex.lowercased() }.filter { !$0.isEmpty })

        var trustedPrefixes = Set<String>()
        var trustedEndpoints = Set<EndpointKey>()

        for device in trusted {
            if let prefix = fingerprintPrefixHex(for: device.fingerprint) {
                trustedPrefixes.insert(prefix)
            }

            if let endpoint = device.manualEndpoint {
                trustedEndpoints.insert(EndpointKey(host: endpoint.host, port: endpoint.port))
            }

            if let host = device.card.host, let port = device.card.port {
                trustedEndpoints.insert(EndpointKey(host: host, port: port))
            }
        }

        let sortedTrusted = trusted.sorted { lhs, rhs in
            let order = lhs.card.deviceName.localizedCaseInsensitiveCompare(rhs.card.deviceName)
            if order != .orderedSame { return order == .orderedAscending }
            if lhs.card.deviceName != rhs.card.deviceName {
                return lhs.card.deviceName < rhs.card.deviceName
            }
            return lhs.fingerprint.lexicographicallyPrecedes(rhs.fingerprint)
        }

        let pairedEntries: [HomeMacEntry] = sortedTrusted.map { device in
            let prefix = fingerprintPrefixHex(for: device.fingerprint)
            let isNearby = prefix.map { nearbyPrefixes.contains($0) } ?? false

            let addressText: String?
            if let endpoint = device.manualEndpoint {
                addressText = formatAddress(host: endpoint.host, port: endpoint.port)
            } else if let host = device.card.host, let port = device.card.port {
                addressText = formatAddress(host: host, port: port)
            } else {
                addressText = nil
            }

            return HomeMacEntry(
                id: "paired:\(NearaServiceTXT.hexString(for: device.fingerprint))",
                name: device.card.deviceName, kind: .paired(fingerprint: device.fingerprint),
                isNearby: isNearby, addressText: addressText)
        }

        let unpairedNearby = nearby.filter { mac in
            !trustedPrefixes.contains(mac.fingerprintPrefixHex.lowercased())
        }.sorted { lhs, rhs in
            let order = lhs.serviceName.localizedCaseInsensitiveCompare(rhs.serviceName)
            if order != .orderedSame { return order == .orderedAscending }
            if lhs.serviceName != rhs.serviceName { return lhs.serviceName < rhs.serviceName }
            return lhs.fingerprintPrefixHex.lowercased() < rhs.fingerprintPrefixHex.lowercased()
        }.map { mac in
            HomeMacEntry(
                id: "nearby:\(mac.serviceName)::\(mac.fingerprintPrefixHex.lowercased())",
                name: mac.serviceName, kind: .nearbyUnpaired(serviceName: mac.serviceName),
                isNearby: true, addressText: nil)
        }

        let unpairedManual = manual.filter { mac in
            !trustedEndpoints.contains(EndpointKey(host: mac.host, port: mac.port))
        }.sorted { lhs, rhs in
            let order = lhs.label.localizedCaseInsensitiveCompare(rhs.label)
            if order != .orderedSame { return order == .orderedAscending }
            if lhs.label != rhs.label { return lhs.label < rhs.label }
            return lhs.id.uuidString < rhs.id.uuidString
        }.map { mac in
            HomeMacEntry(
                id: "manual:\(mac.id.uuidString)", name: mac.label,
                kind: .manualUnpaired(id: mac.id), isNearby: false,
                addressText: formatAddress(host: mac.host, port: mac.port))
        }

        return pairedEntries + unpairedNearby + unpairedManual
    }
}
