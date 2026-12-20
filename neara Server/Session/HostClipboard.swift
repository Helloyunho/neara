//
//  HostClipboard.swift
//  neara Server
//
//  Created by Helloyunho on 12/20/26.
//

import AppKit

/// Watches the Mac's text clipboard and applies text sent from the iPad.
///
/// macOS has no pasteboard-changed notification, so this polls the cheap
/// change counter and reads the text only when it moved.
@MainActor final class HostClipboard {
    // MARK: - Properties

    /// Password managers mark what they copy with this type so clipboard
    /// tools skip it; such copies never leave the Mac.
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private var lastChangeCount = NSPasteboard.general.changeCount
    private var pollTask: Task<Void, Never>?

    /// Called with new text. Set by whoever sends it to the iPad.
    var onChange: ((String) -> Void)?

    // MARK: - Initialization

    init() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.poll()
            }
        }
    }

    deinit { pollTask?.cancel() }

    // MARK: - Private Methods

    private func poll() {
        let pasteboard = NSPasteboard.general

        guard pasteboard.changeCount != lastChangeCount else { return }

        lastChangeCount = pasteboard.changeCount

        guard pasteboard.types?.contains(Self.concealedType) != true,
            let text = pasteboard.string(forType: .string)
        else { return }

        onChange?(text)
    }

    // MARK: - Methods

    /// Puts the iPad's text on the Mac without echoing it back.
    func write(_ text: String) {
        let pasteboard = NSPasteboard.general

        guard pasteboard.string(forType: .string) != text else { return }

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        lastChangeCount = pasteboard.changeCount
    }
}
