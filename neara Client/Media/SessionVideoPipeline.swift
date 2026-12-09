//
//  SessionVideoPipeline.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

@MainActor final class SessionVideoPipeline {
    // MARK: - Private Properties

    private nonisolated let receiver: VideoReceiver

    private var stopped = false

    // MARK: - Properties

    nonisolated let scope: SessionWorkScope
    let renderer: DisplayRenderer

    var context: SessionContext { scope.context }
    var isActive: Bool { !stopped && scope.isActive }

    // MARK: - Initialization

    init(scope: SessionWorkScope, onRecoveryNeeded: @escaping () -> Void) {
        self.scope = scope

        let renderer = DisplayRenderer()
        self.renderer = renderer

        receiver = VideoReceiver(renderer: renderer, onRecoveryNeeded: onRecoveryNeeded)
    }

    // MARK: - Methods

    nonisolated func receiveOffMain(_ message: StreamMessage) -> Bool {
        guard scope.isActive else { return false }

        switch message.type {
        case .videoConfiguration, .videoFrame:
            receiver.receive(message)
            return true

        default: return false
        }
    }

    /// The next feedback report for the Mac.
    nonisolated func takeFeedback() -> VideoFeedback? {
        guard scope.isActive else { return nil }

        return receiver.takeFeedback()
    }

    nonisolated func noteTransportDropOffMain() {
        guard scope.isActive else { return }

        receiver.noteTransportDrop()
    }

    @discardableResult func receive(_ message: StreamMessage) -> Bool {
        guard isActive else { return false }

        switch message.type {
        case .videoConfiguration, .videoFrame:
            receiver.receive(message)
            return true

        default: return false
        }
    }

    func noteTransportDrop() {
        guard isActive else { return }

        receiver.noteTransportDrop()
    }

    func shutdown() {
        guard !stopped else { return }

        stopped = true

        receiver.shutdown()
    }
}
