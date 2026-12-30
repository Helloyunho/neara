//
//  SessionActivityAttributes.swift
//  neara
//
//  Created by Helloyunho on 12/20/26.
//

import ActivityKit
import AppIntents
import Foundation

/// What the session Live Activity shows. The app and the widget extension
/// both compile this file, so they agree on its shape.
nonisolated struct SessionActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        /// The app is in the background: sound keeps playing, but the picture is paused.
        var isVideoPaused: Bool
    }

    let macName: String
    let startedAt: Date
}

/// The Disconnect button on the Live Activity. It runs inside the app, which
/// installs the real work in `SessionActivityEnder.perform` at launch.
struct EndSessionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Disconnect"
    static let isDiscoverable = false

    @MainActor func perform() async throws -> some IntentResult {
        SessionActivityEnder.perform?()

        return .result()
    }
}

enum SessionActivityEnder {
    @MainActor static var perform: (() -> Void)?
}
