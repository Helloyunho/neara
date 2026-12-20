//
//  MacEntity.swift
//  neara Client
//
//  Created by Helloyunho on 12/20/26.
//

import AppIntents
import Foundation

/// A paired Mac, as Shortcuts and Siri see it.
struct MacEntity: AppEntity {
    // MARK: - Properties

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Mac")
    static let defaultQuery = MacEntityQuery()

    /// The Mac's certificate fingerprint in hex.
    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    var fingerprint: Data? { Data(hex: id) }

    // MARK: - Initialization

    init(_ device: TrustedDevice) {
        id = device.fingerprint.map { String(format: "%02x", $0) }.joined()
        name = device.card.deviceName
    }
}

struct MacEntityQuery: EntityQuery {
    // MARK: - Private Methods

    @MainActor private func pairedMacs() -> [MacEntity] {
        let controller = ClientController.shared

        controller.initializeIdentity()

        return controller.trustedDeviceDirectory.devices.map(MacEntity.init)
    }

    // MARK: - Methods

    @MainActor func entities(for identifiers: [String]) async throws -> [MacEntity] {
        pairedMacs().filter { identifiers.contains($0.id) }
    }

    @MainActor func suggestedEntities() async throws -> [MacEntity] { pairedMacs() }
}

extension Data {
    fileprivate init?(hex: String) {
        guard hex.count.isMultiple(of: 2), !hex.isEmpty else { return nil }

        var bytes = [UInt8]()
        var index = hex.startIndex

        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)

            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }

            bytes.append(byte)
            index = next
        }

        self.init(bytes)
    }
}
