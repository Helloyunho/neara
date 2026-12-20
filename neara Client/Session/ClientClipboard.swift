//
//  ClientClipboard.swift
//  neara Client
//
//  Created by Helloyunho on 12/20/26.
//

import UIKit

/// Mirrors the iPad's text clipboard to the Mac while the session holds
/// `.clipboard`, and applies the Mac's clipboard to the iPad.
///
/// Reading another app's copy makes iOS ask the user to allow the paste,
/// so the pasteboard is read only after it changed while neara is in front.
@MainActor final class ClientClipboard {
    // MARK: - Properties

    private static let echoCooldown: Duration = .milliseconds(1500)

    private let send: (String) -> Void
    private var lastChangeCount = UIPasteboard.general.changeCount
    private var observers: [any NSObjectProtocol] = []
    private var readTask: Task<Void, Never>?
    private var suppressSendUntil: ContinuousClock.Instant?
    private var suppressReceiveUntil: ContinuousClock.Instant?

    /// The last text sent or received, so nothing is sent twice or echoed back.
    private var lastText: String?

    // MARK: - Initialization

    init(send: @escaping (String) -> Void) {
        self.send = send

        let center = NotificationCenter.default

        for name in [UIPasteboard.changedNotification, UIApplication.didBecomeActiveNotification] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.sendIfChanged() }
                })
        }
    }

    // MARK: - Private Methods

    /// A change is claimed before the read, so a refused paste prompt is not
    /// asked again until the user copies something new. The read waits a
    /// moment because iOS shows its prompt only once the app is in front.
    private func sendIfChanged() {
        let changeCount = UIPasteboard.general.changeCount

        guard changeCount != lastChangeCount else { return }

        lastChangeCount = changeCount

        if let until = suppressSendUntil, ContinuousClock.now < until { return }

        readTask?.cancel()
        readTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))

            guard !Task.isCancelled, let self, UIApplication.shared.applicationState == .active,
                UIPasteboard.general.hasStrings, let text = UIPasteboard.general.string,
                text != lastText
            else { return }

            if let until = suppressSendUntil, ContinuousClock.now < until { return }

            lastText = text
            suppressReceiveUntil = ContinuousClock.now + Self.echoCooldown
            send(text)
        }
    }

    // MARK: - Methods

    /// Puts the Mac's text on the iPad without echoing it back.
    func write(_ text: String) {
        let now = ContinuousClock.now
        if let until = suppressReceiveUntil, now < until { return }
        guard text != lastText else { return }

        lastText = text
        suppressSendUntil = now + Self.echoCooldown
        UIPasteboard.general.string = text
        lastChangeCount = UIPasteboard.general.changeCount
    }

    func close() {
        readTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }
}
