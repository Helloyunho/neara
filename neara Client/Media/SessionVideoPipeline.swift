//
//  SessionVideoPipeline.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation
import os

@MainActor final class SessionVideoPipeline {
    // MARK: - Private Properties

    private nonisolated let receiver: VideoReceiver

    private var stopped = false
    private nonisolated let paused = OSAllocatedUnfairLock(initialState: false)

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

    /// While the app is in the background the picture is not decoded. Frames
    /// still arrive, so they are dropped here instead of reaching the decoder.
    nonisolated func setPaused(_ isPaused: Bool) { paused.withLock { $0 = isPaused } }

    private nonisolated var isPaused: Bool { paused.withLock { $0 } }

    nonisolated func receiveOffMain(_ message: StreamMessage) -> Bool {
        guard scope.isActive else { return false }

        if isPaused { return message.type == .videoConfiguration || message.type == .videoFrame }

        switch message.type {
        case .videoConfiguration, .videoFrame:
            receiver.receive(message)
            return true

        default: return false
        }
    }

    /// The next feedback report for the Mac.
    nonisolated func takeFeedback() -> VideoFeedback? {
        guard scope.isActive, !isPaused else { return nil }

        return receiver.takeFeedback()
    }

    nonisolated func noteTransportDropOffMain() {
        guard scope.isActive, !isPaused else { return }

        receiver.noteTransportDrop()
    }

    @discardableResult func receive(_ message: StreamMessage) -> Bool {
        guard isActive else { return false }

        if isPaused { return message.type == .videoConfiguration || message.type == .videoFrame }

        switch message.type {
        case .videoConfiguration, .videoFrame:
            receiver.receive(message)
            return true

        default: return false
        }
    }

    func noteTransportDrop() {
        guard isActive, !isPaused else { return }

        receiver.noteTransportDrop()
    }

    func shutdown() {
        guard !stopped else { return }

        stopped = true

        receiver.shutdown()
    }
}
