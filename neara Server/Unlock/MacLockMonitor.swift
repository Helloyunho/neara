//
//  MacLockMonitor.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import CoreGraphics
import Foundation
import Observation

/// Tracks whether the Mac's screen is locked. Lives as long as the app.
@MainActor @Observable final class MacLockMonitor {
    // MARK: - Private Properties

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    // MARK: - Lifecycle

    isolated deinit {
        for observer in observers {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    // MARK: - Private Methods

    private static func currentlyLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }

        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private func observe(_ name: String, locked: Bool) {
        let observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(name), object: nil, queue: .main
        ) { [weak self] _ in
            let monitor = self

            Task { @MainActor in monitor?.setLocked(locked) }
        }

        observers.append(observer)
    }

    private func setLocked(_ locked: Bool) {
        guard isLocked != locked else { return }

        isLocked = locked
        onChange?()
    }

    // MARK: - Properties

    private(set) var isLocked: Bool

    @ObservationIgnored var onChange: (() -> Void)?

    // MARK: - Initialization

    init() {
        isLocked = Self.currentlyLocked()

        observe("com.apple.screenIsLocked", locked: true)
        observe("com.apple.screenIsUnlocked", locked: false)
    }
}
