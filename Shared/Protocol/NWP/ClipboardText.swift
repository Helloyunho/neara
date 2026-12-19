//
//  ClipboardText.swift
//  neara
//
//  Created by Helloyunho on 12/20/26.
//

import Foundation

/// The wire form of a synced clipboard: plain UTF-8 text.
///
/// Anything empty or larger than `maximumByteCount` is not synced, so a
/// huge copy can never stall the control stream that carries it.
nonisolated enum ClipboardText {
    static let maximumByteCount = 64 * 1024

    static func payload(for text: String) -> Data? {
        let data = Data(text.utf8)

        return (1...maximumByteCount).contains(data.count) ? data : nil
    }

    static func text(from payload: Data) -> String? {
        guard (1...maximumByteCount).contains(payload.count) else { return nil }

        return String(data: payload, encoding: .utf8)
    }
}
