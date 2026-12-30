//
//  DeadlineTimer.swift
//  neara
//
//  Created by Helloyunho on 12/5/26.
//

import Foundation

@MainActor final class DeadlineTimer {
    // MARK: - Properties

    private(set) var deadline: ContinuousClock.Instant?
    private var task: Task<Void, Never>?
    private var token: UUID?

    var isBeforeDeadline: Bool {
        guard let deadline else { return false }
        return ContinuousClock().now < deadline
    }

    // MARK: - Lifecycle

    isolated deinit { task?.cancel() }

    // MARK: - Methods

    @discardableResult func arm(duration: Duration, onTimeout: @escaping @MainActor () -> Void)
        -> ContinuousClock.Instant
    {
        cancel()
        let clock = ContinuousClock()
        let target = clock.now.advanced(by: duration)
        let currentToken = UUID()
        deadline = target
        token = currentToken

        task = Task { @MainActor [weak self] in
            do { try await clock.sleep(until: target) } catch { return }

            guard let self, self.token == currentToken else { return }

            self.deadline = nil
            self.task = nil
            self.token = nil
            onTimeout()
        }

        return target
    }

    func cancel() {
        task?.cancel()
        task = nil
        deadline = nil
        token = nil
    }
}
