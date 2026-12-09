//
//  SessionResources.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation
import os

@MainActor final class SessionResources {
    // MARK: - Private Properties

    private var tasks: [Task<Void, Never>] = []
    private var cleanupHandlers: [() -> Void] = []

    // MARK: - Properties

    private(set) var context: SessionContext?

    // MARK: - Methods

    func begin(_ context: SessionContext) throws {
        guard self.context == nil else { throw SessionAuthorizationError.invalidState }

        self.context = context

        NearaLog.session.info("Resources: Session scope started")
    }

    func register(_ task: Task<Void, Never>, context: SessionContext) {
        guard self.context == context else {
            task.cancel()
            return
        }

        tasks.append(task)
    }

    func registerCleanup(context: SessionContext, _ handler: @escaping () -> Void) {
        guard self.context == context else {
            handler()
            return
        }

        cleanupHandlers.append(handler)
    }

    func end(_ context: SessionContext) {
        guard self.context == context else { return }

        endAll()
    }

    func accepts(_ scope: SessionWorkScope) -> Bool {
        context == scope.context && scope.isActive && !Task.isCancelled
    }

    @discardableResult func adopt<Resource>(
        _ resource: Resource, scope: SessionWorkScope, cleanup: @escaping (Resource) -> Void
    ) -> Bool {
        guard accepts(scope) else {
            cleanup(resource)
            return false
        }

        cleanupHandlers.append { cleanup(resource) }

        return true
    }

    func endAll() {
        let oldContext = context
        let oldTasks = tasks
        let oldHandlers = cleanupHandlers

        context = nil

        tasks.removeAll()
        cleanupHandlers.removeAll()

        for task in oldTasks { task.cancel() }
        for handler in oldHandlers.reversed() { handler() }

        if let oldContext {
            NearaLog.session.info(
                "Resources: Session scope closed: \(String(describing: oldContext.sessionID), privacy: .public)"
            )
        }
    }
}
