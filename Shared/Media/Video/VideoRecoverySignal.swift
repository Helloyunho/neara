//
//  VideoRecoverySignal.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

nonisolated final class VideoRecoverySignal: @unchecked Sendable {

    private let lock = NSLock()

    private var pending = false
    private var closed = false

    @discardableResult func signal() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard !closed, !pending else { return false }

        pending = true
        return true
    }

    func consume() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard !closed, pending else { return false }

        pending = false
        return true
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }

        closed = true
        pending = false
    }
}
