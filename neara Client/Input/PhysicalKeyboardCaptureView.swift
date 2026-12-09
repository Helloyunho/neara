//
//  PhysicalKeyboardCaptureView.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import SwiftUI
import UIKit

final class PhysicalKeyboardCaptureUIView: UIView {
    // MARK: - Private Properties

    private let tracker = PhysicalKeyboardTracker()

    private weak var sender: SessionKeyboardSender?
    private var captureRequested = false

    // MARK: - Private Methods

    private func attemptCaptureWithRetry() {
        guard captureRequested else { return }

        if startCapture() { return }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.captureRequested, !self.isFirstResponder else { return }

            _ = self.startCapture()
        }
    }

    // MARK: - Properties

    override var canBecomeFirstResponder: Bool { sender?.isActive == true }
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    // MARK: - Methods

    func configure(sender newSender: SessionKeyboardSender?) {
        guard sender !== newSender else { return }

        stopCapture()

        sender = newSender

        tracker.onSnapshotChanged = { [weak newSender] input in
            guard let newSender, newSender.isActive else { return }

            newSender.send(input)
        }
    }

    @discardableResult func startCapture() -> Bool {
        guard window != nil, sender?.isActive == true else { return false }
        guard !isFirstResponder else { return true }

        tracker.reset()

        return becomeFirstResponder()
    }

    func stopCapture() {
        tracker.cancelAll()

        if isFirstResponder { _ = resignFirstResponder() }

        tracker.reset()
    }

    override func resignFirstResponder() -> Bool {
        tracker.cancelAll()

        return super.resignFirstResponder()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isFirstResponder, sender?.isActive == true else {
            super.pressesBegan(presses, with: event)
            return
        }

        let handled = tracker.began(presses)
        let remaining = presses.subtracting(handled)
        if !remaining.isEmpty { super.pressesBegan(remaining, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isFirstResponder, sender?.isActive == true else {
            super.pressesEnded(presses, with: event)
            return
        }

        let handled = tracker.ended(presses)
        let remaining = presses.subtracting(handled)
        if !remaining.isEmpty { super.pressesEnded(remaining, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        tracker.cancelAll()

        super.pressesCancelled(presses, with: event)
    }

    func setCaptureRequested(_ requested: Bool) {
        captureRequested = requested

        if requested { attemptCaptureWithRetry() } else { stopCapture() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()

        if window == nil { stopCapture() } else if captureRequested { attemptCaptureWithRetry() }
    }
}

struct PhysicalKeyboardCaptureView: UIViewRepresentable {

    let sender: SessionKeyboardSender?
    let captureRequested: Bool

    static func dismantleUIView(_ uiView: PhysicalKeyboardCaptureUIView, coordinator: ()) {
        uiView.setCaptureRequested(false)
        uiView.configure(sender: nil)
    }

    func makeUIView(context: Context) -> PhysicalKeyboardCaptureUIView {
        let view = PhysicalKeyboardCaptureUIView(frame: .zero)

        view.backgroundColor = .clear

        view.configure(sender: sender)
        view.setCaptureRequested(captureRequested)

        return view
    }

    func updateUIView(_ uiView: PhysicalKeyboardCaptureUIView, context: Context) {
        uiView.configure(sender: sender)
        uiView.setCaptureRequested(captureRequested)
    }
}
