//
//  PairingDoorbellClient.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation
import Network

@MainActor enum PairingDoorbellClient {

    static let defaultTimeout: Duration = .seconds(5)

    static func ring(endpoint: NWEndpoint, deviceName: String) async throws -> PairingDoorbellReply
    {
        let request = PairingDoorbellRequest(deviceName: deviceName)
        var wireRequest = try request.serialize()
        wireRequest.append(0x0A)

        let operation = DoorbellRingOperation(
            endpoint: endpoint, wireRequest: wireRequest, timeout: defaultTimeout)

        return try await operation.run()
    }

    static func ring(host: DiscoveredHost, deviceName: String) async throws -> PairingDoorbellReply
    {
        guard let doorbellPort = host.doorbellPort, doorbellPort != 0,
            let port = NWEndpoint.Port(rawValue: doorbellPort)
        else { throw PairingDoorbellError.invalidEndpoint }

        let endpoint: NWEndpoint
        switch host.endpoint {
        case .hostPort(let nwHost, _): endpoint = .hostPort(host: nwHost, port: port)

        case .service(let name, let type, let domain, _):
            let hostName = try await BonjourHostResolver.resolve(
                name: name, type: type, domain: domain, timeout: defaultTimeout)
            endpoint = .hostPort(host: NWEndpoint.Host(hostName), port: port)

        default: throw PairingDoorbellError.invalidEndpoint
        }

        return try await ring(endpoint: endpoint, deviceName: deviceName)
    }
}

@MainActor private final class DoorbellRingOperation {
    // MARK: - Private Properties

    private static let maximumBufferedBytes = PairingDoorbellReply.maximumPayloadSize + 1

    private let connection: NWConnection
    private let wireRequest: Data
    private let timeout: Duration

    private var buffer = Data()
    private var requestSent = false
    private var isCancelled = false

    private var timeoutTask: Task<Void, Never>?
    private var continuation: CheckedContinuation<PairingDoorbellReply, Error>?

    // MARK: - Private Methods

    private func start() {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        timeoutTask = Task { @MainActor [weak self] in
            do { try await clock.sleep(until: deadline) } catch { return }

            guard let self, !Task.isCancelled else { return }

            self.finish(.failure(PairingDoorbellError.timedOut))
        }

        connection.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self else { return }

                switch state {
                case .ready:
                    guard !self.requestSent else { return }

                    self.requestSent = true
                    self.sendRequest()
                    self.receiveReply()

                case .failed(let error):
                    self.finish(
                        .failure(PairingDoorbellError.connectionFailed(String(describing: error))))

                case .cancelled:
                    self.finish(.failure(PairingDoorbellError.connectionFailed("cancelled")))

                default: break
                }
            }
        }

        connection.start(queue: .main)
    }

    private func sendRequest() {
        connection.send(
            content: wireRequest, contentContext: .defaultMessage, isComplete: true,
            completion: .contentProcessed { [weak self] error in
                guard let error else { return }

                let description = String(describing: error)
                DispatchQueue.main.async {
                    self?.finish(.failure(PairingDoorbellError.connectionFailed(description)))
                }
            })
    }

    private func receiveReply() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maximumBufferedBytes) {
            [weak self] data, _, isComplete, error in
            DispatchQueue.main.async {
                guard let self, self.continuation != nil else { return }

                if let error {
                    self.finish(
                        .failure(PairingDoorbellError.connectionFailed(String(describing: error))))
                    return
                }

                if let data, !data.isEmpty {
                    guard self.buffer.count + data.count <= Self.maximumBufferedBytes else {
                        self.finish(.failure(PairingDoorbellError.payloadTooLarge))
                        return
                    }

                    self.buffer.append(data)

                    if let newlineIndex = self.buffer.firstIndex(of: 0x0A) {
                        let trailingStart = self.buffer.index(after: newlineIndex)
                        guard trailingStart == self.buffer.endIndex else {
                            self.finish(.failure(PairingDoorbellError.invalidMessage))
                            return
                        }

                        let payload = Data(self.buffer[..<newlineIndex])
                        self.decodeAndFinish(payload)
                        return
                    }
                }

                if isComplete {
                    guard !self.buffer.isEmpty else {
                        self.finish(.failure(PairingDoorbellError.invalidMessage))
                        return
                    }

                    self.decodeAndFinish(self.buffer)
                    return
                }

                guard self.buffer.count < Self.maximumBufferedBytes else {
                    self.finish(.failure(PairingDoorbellError.payloadTooLarge))
                    return
                }

                self.receiveReply()
            }
        }
    }

    private func decodeAndFinish(_ payload: Data) {
        do {
            let reply = try PairingDoorbellReply.deserialize(payload)
            finish(.success(reply))
        } catch { finish(.failure(error)) }
    }

    private func finish(_ result: Result<PairingDoorbellReply, Error>) {
        guard let continuation = self.continuation else { return }

        self.continuation = nil

        timeoutTask?.cancel()
        timeoutTask = nil

        connection.stateUpdateHandler = nil
        connection.cancel()

        continuation.resume(with: result)
    }

    // MARK: - Initialization

    init(endpoint: NWEndpoint, wireRequest: Data, timeout: Duration) {
        self.connection = NWConnection(to: endpoint, using: .tcp)
        self.wireRequest = wireRequest
        self.timeout = timeout
    }

    // MARK: - Methods

    func run() async throws -> PairingDoorbellReply {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if self.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                self.continuation = continuation
                self.start()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self else { return }

                self.isCancelled = true
                self.finish(.failure(CancellationError()))
            }
        }
    }
}

@MainActor private final class BonjourHostResolver: NSObject, NetServiceDelegate {
    // MARK: - Private Properties

    private let service: NetService
    private let timeout: Duration

    private var isCancelled = false

    private var timeoutTask: Task<Void, Never>?
    private var continuation: CheckedContinuation<String, Error>?

    // MARK: - Private Initialization

    private init(name: String, type: String, domain: String, timeout: Duration) {
        self.service = NetService(domain: domain, type: type, name: name)
        self.timeout = timeout
        super.init()
    }

    // MARK: - Private Methods

    private func run() async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if self.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                self.continuation = continuation
                self.start()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self else { return }

                self.isCancelled = true
                self.finish(.failure(CancellationError()))
            }
        }
    }

    private func start() {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        timeoutTask = Task { @MainActor [weak self] in
            do { try await clock.sleep(until: deadline) } catch { return }

            guard let self, !Task.isCancelled else { return }

            self.finish(.failure(PairingDoorbellError.timedOut))
        }

        service.delegate = self
        service.resolve(withTimeout: 5.0)
    }

    private func finish(_ result: Result<String, Error>) {
        guard let continuation = self.continuation else { return }

        self.continuation = nil

        timeoutTask?.cancel()
        timeoutTask = nil

        service.delegate = nil
        service.stop()

        continuation.resume(with: result)
    }

    // MARK: - Methods

    static func resolve(name: String, type: String, domain: String, timeout: Duration) async throws
        -> String
    {
        let resolver = BonjourHostResolver(name: name, type: type, domain: domain, timeout: timeout)
        return try await resolver.run()
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        let hostName = sender.hostName
        Task { @MainActor [weak self] in
            if let hostName, !hostName.isEmpty {
                self?.finish(.success(hostName))
            } else {
                self?.finish(.failure(PairingDoorbellError.invalidEndpoint))
            }
        }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        Task { @MainActor [weak self] in
            self?.finish(.failure(PairingDoorbellError.invalidEndpoint))
        }
    }
}
