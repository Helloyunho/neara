//
//  PairingDoorbellListener.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation
import Network
import os

@MainActor final class PairingDoorbellListener {
    // MARK: - Private Types

    private final class PendingConnection {
        let id: UUID
        let connection: NWConnection
        var buffer = Data()
        var isResponding = false
        var timeoutTask: Task<Void, Never>?

        init(id: UUID, connection: NWConnection) {
            self.id = id
            self.connection = connection
        }
    }

    // MARK: - Private Properties

    private static let maximumConcurrentConnections = 4
    private static let connectionTimeout: Duration = .seconds(5)
    private static let maximumBufferedBytes = PairingDoorbellRequest.maximumPayloadSize + 1

    private var listener: NWListener?
    private var generation: UUID?
    private var pendingConnections: [UUID: PendingConnection] = [:]

    private var onReady: (@MainActor (UInt16) -> Void)?
    private var onRequest: (@MainActor (PairingDoorbellRequest, String) -> PairingDoorbellOutcome)?

    // MARK: - Private Methods

    private static func sourceIdentifier(for endpoint: NWEndpoint) -> String {
        switch endpoint {
        case .hostPort(let host, _):
            return String(describing: host)
        default:
            return String(describing: endpoint)
        }
    }

    private func handleListenerState(_ state: NWListener.State, listener: NWListener) {
        switch state {
        case .ready:
            guard let boundPort = listener.port?.rawValue, boundPort != 0 else {
                stop()
                return
            }

            port = boundPort
            NearaLog.pairing.info("Doorbell: listener ready on port \(boundPort, privacy: .public)")
            onReady?(boundPort)

        case .failed(let error):
            NearaLog.pairing.error(
                "Doorbell: listener failed: \(String(describing: error), privacy: .public)")
            stop()

        case .cancelled: stop()

        default: break
        }
    }

    private func accept(_ connection: NWConnection, generation: UUID) {
        guard self.generation == generation,
            pendingConnections.count < Self.maximumConcurrentConnections
        else {
            connection.cancel()
            return
        }

        let id = UUID()
        let pending = PendingConnection(id: id, connection: connection)
        pendingConnections[id] = pending

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: Self.connectionTimeout)

        pending.timeoutTask = Task { @MainActor [weak self] in
            do { try await clock.sleep(until: deadline) } catch { return }

            guard let self, !Task.isCancelled, self.generation == generation else { return }

            self.closeConnection(id: id)
        }

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            DispatchQueue.main.async {
                guard let self, let connection, self.generation == generation,
                    let current = self.pendingConnections[id], current.connection === connection
                else { return }

                switch state {
                case .ready: self.receive(from: current, generation: generation)

                case .failed, .cancelled: self.closeConnection(id: id)

                default: break
                }
            }
        }

        connection.start(queue: .main)
    }

    private func receive(from pending: PendingConnection, generation: UUID) {
        let id = pending.id

        pending.connection.receive(
            minimumIncompleteLength: 1, maximumLength: Self.maximumBufferedBytes
        ) { [weak self, weak connection = pending.connection] data, _, isComplete, error in
            DispatchQueue.main.async {
                guard let self, let connection, self.generation == generation,
                    let current = self.pendingConnections[id], current.connection === connection,
                    !current.isResponding
                else { return }

                if error != nil {
                    self.closeConnection(id: id)
                    return
                }

                if let data, !data.isEmpty {
                    guard current.buffer.count + data.count <= Self.maximumBufferedBytes else {
                        self.closeConnection(id: id)
                        return
                    }

                    current.buffer.append(data)

                    if let newlineIndex = current.buffer.firstIndex(of: 0x0A) {
                        let trailingStart = current.buffer.index(after: newlineIndex)
                        guard trailingStart == current.buffer.endIndex else {
                            self.closeConnection(id: id)
                            return
                        }

                        let payload = Data(current.buffer[..<newlineIndex])
                        self.handlePayload(payload, for: current, generation: generation)
                        return
                    }
                }

                if isComplete {
                    guard !current.buffer.isEmpty else {
                        self.closeConnection(id: id)
                        return
                    }

                    self.handlePayload(current.buffer, for: current, generation: generation)
                    return
                }

                guard current.buffer.count < Self.maximumBufferedBytes else {
                    self.closeConnection(id: id)
                    return
                }

                self.receive(from: current, generation: generation)
            }
        }
    }

    private func handlePayload(_ payload: Data, for pending: PendingConnection, generation: UUID) {
        pending.isResponding = true

        do {
            let request = try PairingDoorbellRequest.deserialize(payload)
            let source = Self.sourceIdentifier(for: pending.connection.endpoint)
            let outcome = onRequest?(request, source) ?? .busy
            let reply = PairingDoorbellReply(outcome: outcome)
            var wireReply = try reply.serialize()
            wireReply.append(0x0A)

            let id = pending.id
            pending.connection.send(
                content: wireReply, contentContext: .finalMessage, isComplete: true,
                completion: .contentProcessed { [weak self] _ in
                    DispatchQueue.main.async {
                        guard let self, self.generation == generation else { return }

                        self.closeConnection(id: id)
                    }
                })
        } catch { closeConnection(id: pending.id) }
    }

    private func closeConnection(id: UUID) {
        guard let pending = pendingConnections.removeValue(forKey: id) else { return }

        pending.timeoutTask?.cancel()
        pending.timeoutTask = nil
        pending.connection.stateUpdateHandler = nil
        pending.connection.cancel()
    }

    // MARK: - Properties

    private(set) var port: UInt16?
    private(set) var isRunning = false

    // MARK: - Methods

    func start(
        port requestedPort: UInt16 = 0, onReady: (@MainActor (UInt16) -> Void)? = nil,
        onRequest: @escaping @MainActor (PairingDoorbellRequest, String) -> PairingDoorbellOutcome
    ) throws {
        guard listener == nil else { return }

        let newListener: NWListener
        if requestedPort == 0 {
            newListener = try NWListener(using: .tcp)
        } else {
            guard let endpointPort = NWEndpoint.Port(rawValue: requestedPort) else {
                throw NearaTransportError.invalidPort
            }

            newListener = try NWListener(using: .tcp, on: endpointPort)
        }

        let currentGeneration = UUID()
        generation = currentGeneration
        listener = newListener
        self.onReady = onReady
        self.onRequest = onRequest
        isRunning = true

        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            DispatchQueue.main.async {
                guard let self, let newListener, self.listener === newListener,
                    self.generation == currentGeneration
                else { return }

                self.handleListenerState(state, listener: newListener)
            }
        }

        newListener.newConnectionHandler = { [weak self, weak newListener] connection in
            DispatchQueue.main.async {
                guard let self, let newListener, self.listener === newListener,
                    self.generation == currentGeneration
                else {
                    connection.cancel()
                    return
                }

                self.accept(connection, generation: currentGeneration)
            }
        }

        newListener.start(queue: .main)
    }

    func stop() {
        generation = nil
        port = nil
        isRunning = false
        onReady = nil
        onRequest = nil

        let oldListener = listener
        listener = nil
        oldListener?.stateUpdateHandler = nil
        oldListener?.newConnectionHandler = nil
        oldListener?.cancel()

        let oldConnections = pendingConnections
        pendingConnections.removeAll()
        for pending in oldConnections.values {
            pending.timeoutTask?.cancel()
            pending.timeoutTask = nil
            pending.connection.stateUpdateHandler = nil
            pending.connection.cancel()
        }
    }
}
