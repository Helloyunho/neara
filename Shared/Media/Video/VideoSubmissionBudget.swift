//
//  VideoSubmissionBudget.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

nonisolated final class VideoSubmissionBudget: @unchecked Sendable {
    // MARK: - Private Properties

    private let lock = NSLock()

    private var outstanding = 0
    private var closed = false

    // MARK: - Private Methods

    private func release() {
        lock.lock()
        defer { lock.unlock() }

        precondition(outstanding > 0)

        outstanding -= 1
    }

    // MARK: - Types

    nonisolated final class Ticket: @unchecked Sendable {
        private let lock = NSLock()

        private var owner: VideoSubmissionBudget?

        fileprivate init(owner: VideoSubmissionBudget) { self.owner = owner }

        deinit { finish() }

        func finish() {
            lock.lock()

            let oldOwner = owner
            owner = nil

            lock.unlock()

            oldOwner?.release()
        }
    }

    // MARK: - Properties

    let limit: Int

    var outstandingCount: Int {
        lock.lock()
        defer { lock.unlock() }

        return outstanding
    }

    // MARK: - Initialization

    init(limit: Int) {
        precondition(limit > 0)
        self.limit = limit
    }

    // MARK: - Methods

    func acquire() -> Ticket? {
        lock.lock()
        defer { lock.unlock() }

        guard !closed, outstanding < limit else { return nil }

        outstanding += 1

        return Ticket(owner: self)
    }

    @discardableResult func close() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard !closed else { return false }

        closed = true
        return true
    }
}
