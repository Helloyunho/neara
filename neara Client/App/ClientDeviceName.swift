//
//  ClientDeviceName.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation

/// The name this iPad gives itself when pairing. iPadOS only tells apps
/// "iPad", so the default adds a short tag from the device identity to
/// tell two iPads apart; people can rename it in Settings.
enum ClientDeviceName {

    static let defaultsKey = "neara.deviceName"
    nonisolated static let maximumCharacters = 40

    static func stored(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: defaultsKey).flatMap(sanitized)
    }

    static func store(_ name: String?, defaults: UserDefaults = .standard) {
        if let name = name.flatMap(sanitized) {
            defaults.set(name, forKey: defaultsKey)
        } else {
            defaults.removeObject(forKey: defaultsKey)
        }
    }

    /// "iPad (3F2A)", from the first two bytes of the certificate
    /// fingerprint.
    static func defaultName(fingerprint: Data) -> String {
        let tag = fingerprint.prefix(2).map { String(format: "%02X", $0) }.joined()
        return tag.isEmpty ? "device" : "device (\(tag))"
    }

    /// Trims whitespace, folds line breaks into spaces and caps the
    /// length. Returns nil when nothing is left.
    nonisolated static func sanitized(_ raw: String) -> String? {
        let folded = raw.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)

        guard !folded.isEmpty else { return nil }

        var name = String(folded.prefix(maximumCharacters))

        // PairingCard allows at most 128 UTF-8 bytes.
        while name.utf8.count > 128 { name.removeLast() }
        return name
    }
}
