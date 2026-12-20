//
//  SessionActivityController.swift
//  neara Client
//
//  Created by Helloyunho on 12/20/26.
//

import ActivityKit
import Foundation
import os

/// The Live Activity that stays on the Lock Screen and in the Dynamic Island
/// while a session runs.
@MainActor final class SessionActivityController {
    // MARK: - Private Properties

    private var activity: Activity<SessionActivityAttributes>?

    // MARK: - Initialization

    init(macName: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        do {
            activity = try Activity.request(
                attributes: SessionActivityAttributes(macName: macName, startedAt: .now),
                content: .init(state: .init(isVideoPaused: false), staleDate: nil))
        } catch {
            NearaLog.session.error(
                "Live Activity could not start: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - Methods

    /// Activities from a run that was killed would otherwise sit there forever.
    static func endStaleActivities() {
        for activity in Activity<SessionActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func setVideoPaused(_ paused: Bool) {
        guard let activity else { return }

        Task { await activity.update(.init(state: .init(isVideoPaused: paused), staleDate: nil)) }
    }

    func end() {
        guard let activity else { return }

        self.activity = nil

        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
