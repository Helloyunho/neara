//
//  SessionFence.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

nonisolated final class SessionFence: @unchecked Sendable {
    // MARK: - Private Properties

    private let lock = NSLock()
    private var transportGeneration: UUID?
    private var authenticatedConnectionID: UUID?
    private var activeContext: SessionContext?

    // MARK: - Methods

    func beginTransport() -> UUID {
        lock.lock()
        defer { lock.unlock() }

        let generation = UUID()

        transportGeneration = generation
        authenticatedConnectionID = nil
        activeContext = nil

        return generation
    }

    func isCurrentTransport(_ generation: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        return transportGeneration == generation
    }

    @discardableResult func bindConnection(_ connectionID: UUID, generation: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard transportGeneration == generation, authenticatedConnectionID == nil,
            activeContext == nil
        else { return false }

        authenticatedConnectionID = connectionID

        return true
    }

    func closeConnection(_ connectionID: UUID, generation: UUID) {
        lock.lock()
        defer { lock.unlock() }

        guard transportGeneration == generation, authenticatedConnectionID == connectionID else {
            return
        }

        authenticatedConnectionID = nil
        activeContext = nil
    }

    func closeTransport(generation: UUID) {
        lock.lock()
        defer { lock.unlock() }

        guard transportGeneration == generation else { return }

        transportGeneration = nil
        authenticatedConnectionID = nil
        activeContext = nil
    }

    func closeAllTransports() {
        lock.lock()
        defer { lock.unlock() }

        transportGeneration = nil
        authenticatedConnectionID = nil
        activeContext = nil
    }

    @discardableResult func activate(_ context: SessionContext) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard transportGeneration != nil, authenticatedConnectionID == context.connectionID,
            activeContext == nil
        else { return false }

        activeContext = context

        return true
    }

    func isActive(_ context: SessionContext) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        return activeContext == context
    }

    func revoke(_ context: SessionContext) {
        lock.lock()
        defer { lock.unlock() }

        guard activeContext == context else { return }

        activeContext = nil
    }

    func revokeAll() {
        lock.lock()
        defer { lock.unlock() }

        activeContext = nil
    }

    @discardableResult func performIfActive(_ context: SessionContext, _ operation: () -> Void)
        -> Bool
    {
        lock.lock()
        defer { lock.unlock() }

        guard transportGeneration != nil, authenticatedConnectionID == context.connectionID,
            activeContext == context
        else { return false }

        operation()

        return true
    }

    @discardableResult func performIfAuthenticated(connectionID: UUID, _ operation: () -> Void)
        -> Bool
    {
        lock.lock()
        defer { lock.unlock() }

        guard transportGeneration != nil, authenticatedConnectionID == connectionID else {
            return false
        }

        operation()

        return true
    }
}

nonisolated struct SessionContext: Equatable, Hashable, Sendable {
    let connectionID: UUID
    let sessionID: UUID
}

nonisolated struct SessionWorkScope: Sendable {
    private let fence: SessionFence
    let context: SessionContext

    var isActive: Bool { fence.isActive(context) }

    init(context: SessionContext, fence: SessionFence) {
        self.context = context
        self.fence = fence
    }

    func checkActive() throws {
        try Task.checkCancellation()

        guard isActive else { throw SessionWorkError.inactiveSession }
    }

    @discardableResult func performIfActive(_ operation: () -> Void) -> Bool {
        guard !Task.isCancelled else { return false }

        return fence.performIfActive(context, operation)
    }
}

enum SessionWorkError: Error, Equatable { case inactiveSession }
