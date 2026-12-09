//
//  NearaConnection.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation
import Network
import Security
import os

final class NearaConnection {

    // MARK: - Private Properties

    private let transportLabelLock = NSLock()
    private var authenticationDeadline: ContinuousClock.Instant?
    private var authenticationTimeoutTask: Task<Void, Never>?
    private var _transportLabel: String?

    // MARK: - Private Methods

    private func updateTransportLabel(for path: NWPath) {
        let label: String?
        if path.usesInterfaceType(.wiredEthernet)
            || (!path.usesInterfaceType(.wifi)
                && path.availableInterfaces.contains(where: {
                    $0.type == .other && $0.name.hasPrefix("en")
                }))
        {
            label = String(
                localized: "Wired", comment: "Network transport shown in the stats overlay.")
        } else if path.usesInterfaceType(.wifi) {
            label = String(
                localized: "Wi-Fi", comment: "Network transport shown in the stats overlay.")
        } else {
            label = nil
        }

        transportLabelLock.lock()
        let changed = _transportLabel != label
        _transportLabel = label
        transportLabelLock.unlock()

        if changed, let label {
            NearaLog.network.info("Transport path: \(label, privacy: .public)")
        }
    }

    private func clearTransportLabel() {
        transportLabelLock.lock()
        _transportLabel = nil
        transportLabelLock.unlock()
    }

    private func installGroupHandlers(
        on group: NWConnectionGroup, connectionID: UUID, generation: UUID,
        expectedHostFingerprint: Data, configuration: NearaConnectionConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        group.stateUpdateHandler = { [weak self, weak group] state in

            guard let self, let group, self.group === group, self.connectionID == connectionID,
                self.sessionFence.isCurrentTransport(generation)
            else { return }

            switch state {
            case .ready:
                self.handleGroupReady(
                    group, connectionID: connectionID, generation: generation,
                    expectedHostFingerprint: expectedHostFingerprint, configuration: configuration)

            case .failed(let error):
                self.closeCurrentTransport(
                    generation: generation, reason: .connectionFailed(String(describing: error)))

            case .cancelled: self.closeCurrentTransport(generation: generation, reason: .cancelled)

            default: break
            }
        }

        group.newConnectionHandler = { [weak self] stream in

            guard let self, self.connectionID == connectionID,
                self.sessionFence.isCurrentTransport(generation)
            else {
                stream.cancel()
                return
            }

            guard self.authenticatedConnectionID == connectionID else {
                stream.cancel()
                self.closeCurrentTransport(
                    generation: generation,
                    reason: .framingFailed("Unexpected stream before authentication"))
                return
            }

            self.acceptVideoStream(
                stream, connectionID: connectionID, generation: generation,
                configuration: configuration)
        }
    }

    private func handleGroupReady(
        _ group: NWConnectionGroup, connectionID: UUID, generation: UUID,
        expectedHostFingerprint: Data, configuration: NearaConnectionConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard authenticatedConnectionID == nil else { return }

        guard
            TransportLifecyclePolicy.permitsAuthentication(
                now: ContinuousClock().now, deadline: authenticationDeadline)
        else {
            closeCurrentTransport(generation: generation, reason: .authenticationTimedOut)
            return
        }

        guard
            let quicMetadata = group.metadata(definition: NWProtocolQUIC.definition)
                as? NWProtocolQUIC.Metadata,
            TLSConfiguration.verifiedPeerFingerprint(
                from: quicMetadata.securityProtocolMetadata,
                allowedFingerprints: [expectedHostFingerprint], expectedRole: .host)
                == expectedHostFingerprint
        else {
            closeCurrentTransport(
                generation: generation,
                reason: .connectionFailed("TLS host certificate verification failed"))
            return
        }

        quicMetadata.keepAlive = .seconds(Int(TLSConfiguration.sessionKeepaliveInterval))

        let extractedControl = group.extract(
            connectionTo: nil, using: TLSConfiguration.sessionQUICOptions())
        let extractedInput = group.extract(
            connectionTo: nil, using: TLSConfiguration.sessionQUICOptions(unidirectional: true))
        let extractedDatagram = group.extract(
            connectionTo: nil, using: TLSConfiguration.sessionQUICOptions(datagram: true))

        guard let controlStream = extractedControl, let inputStream = extractedInput,
            let datagramFlow = extractedDatagram
        else {
            extractedControl?.cancel()
            extractedInput?.cancel()
            extractedDatagram?.cancel()

            closeCurrentTransport(
                generation: generation,
                reason: .connectionFailed("Failed to open QUIC session streams"))
            return
        }

        guard sessionFence.bindConnection(connectionID, generation: generation) else {
            controlStream.cancel()
            inputStream.cancel()
            datagramFlow.cancel()
            group.cancel()
            return
        }

        self.controlStream = controlStream
        self.inputStream = inputStream
        self.datagramFlow = datagramFlow

        installOutboundStreamFailureHandler(
            on: controlStream, connectionID: connectionID, generation: generation)
        installOutboundStreamFailureHandler(
            on: inputStream, connectionID: connectionID, generation: generation)

        controlStream.pathUpdateHandler = { [weak self] path in
            self?.updateTransportLabel(for: path)
        }

        controlStream.start(queue: queue)
        inputStream.start(queue: queue)
        datagramFlow.start(queue: queue)

        authenticatedConnectionID = connectionID

        clearAuthenticationTimeout()

        NearaLog.network.info("Mutual TLS established")

        deliver(
            .authenticated(connectionID: connectionID), generation: generation, using: configuration
        )

        receiveControl(
            from: controlStream, connectionID: connectionID, generation: generation,
            configuration: configuration)

        receiveAudioDatagram(
            from: datagramFlow, connectionID: connectionID, generation: generation,
            configuration: configuration)
    }

    private func clearTransportState() {
        videoEventBudget.close()

        dispatchPrecondition(condition: .onQueue(queue))

        clearAuthenticationTimeout()
        clearTransportLabel()

        let oldGroup = group
        let oldControlStream = controlStream
        let oldInputStream = inputStream
        let oldDatagramFlow = datagramFlow
        let oldVideoStreams = Array(activeVideoStreams.values)

        group = nil
        controlStream = nil
        inputStream = nil
        datagramFlow = nil
        activeVideoStreams.removeAll()
        completedVideoStreams = 0
        advertisedMaxVideoStreams = TLSConfiguration.sessionInitialMaxUnidirectionalStreams

        connectionID = nil
        authenticatedConnectionID = nil

        activeConfiguration = nil
        activeGeneration = nil

        controlFramer = StreamFramer()
        videoReorderBuffer.reset()
        scheduledReorderDeadline = nil
        activeVideoFastPath = nil

        for stream in oldVideoStreams {
            stream.stateUpdateHandler = nil
            stream.cancel()
        }

        oldDatagramFlow?.stateUpdateHandler = nil
        oldDatagramFlow?.cancel()

        oldInputStream?.stateUpdateHandler = nil
        oldInputStream?.cancel()

        oldControlStream?.stateUpdateHandler = nil
        oldControlStream?.cancel()

        oldGroup?.newConnectionHandler = nil
        oldGroup?.cancel()
    }

    private func clearAuthenticationTimeout() {
        dispatchPrecondition(condition: .onQueue(queue))

        authenticationTimeoutTask?.cancel()
        authenticationTimeoutTask = nil

        authenticationDeadline = nil
    }

    private func startAuthenticationTimeout(generation: UUID, connectionID: UUID) {
        dispatchPrecondition(condition: .onQueue(queue))

        clearAuthenticationTimeout()

        let clock = ContinuousClock()

        let deadline = clock.now.advanced(by: .seconds(10))

        authenticationDeadline = deadline

        authenticationTimeoutTask = Task { [weak self] in

            do { try await clock.sleep(until: deadline) } catch { return }

            guard !Task.isCancelled else { return }

            self?.enqueueAuthenticationTimeout(
                generation: generation, connectionID: connectionID, deadline: deadline)
        }
    }

    private func enqueueAuthenticationTimeout(
        generation: UUID, connectionID: UUID, deadline: ContinuousClock.Instant
    ) {
        queue.async { [weak self] in
            guard let self else { return }

            guard
                TransportLifecyclePolicy.shouldExpireAuthentication(
                    now: ContinuousClock().now,

                    scheduledDeadline: deadline, activeDeadline: self.authenticationDeadline,

                    scheduledConnectionID: connectionID,

                    activeConnectionID: self.connectionID,

                    authenticatedConnectionID: self.authenticatedConnectionID,

                    generation: generation, fence: self.sessionFence)
            else { return }

            NearaLog.network.warning("Authentication timed out")

            self.closeCurrentTransport(generation: generation, reason: .authenticationTimedOut)
        }
    }

    // MARK: - Types

    /// Allows authorized video frames to bypass `@MainActor` and feed
    /// `VideoReceiver` / `VideoDecoder` directly on the network queue.
    struct VideoFastPath: @unchecked Sendable {
        let context: SessionContext
        let grant: SessionGrant
        let onVideoMessage: (StreamMessage) -> Bool
        let onVideoDropped: () -> Void
        let onFrameStats: (Int, UInt64) -> Void
    }

    // MARK: - Properties

    let queue = DispatchQueue(label: "neara.network.client", qos: .userInteractive)
    let sessionFence = SessionFence()

    var videoEventBudget = VideoSubmissionBudget(limit: 16)

    /// True after a video frame was dropped and before the next one
    /// is accepted, so one burst of drops sends one marker.
    var videoDropMarkerSent = false

    var group: NWConnectionGroup?
    var controlStream: NWConnection?
    var inputStream: NWConnection?
    var datagramFlow: NWConnection?
    var droppedMicrophoneDatagrams: UInt64 = 0
    var activeVideoStreams: [ObjectIdentifier: NWConnection] = [:]

    var completedVideoStreams = 0
    var advertisedMaxVideoStreams = TLSConfiguration.sessionInitialMaxUnidirectionalStreams

    var connectionID: UUID?
    var authenticatedConnectionID: UUID?
    var controlFramer = StreamFramer()

    var videoReorderBuffer = VideoFrameReorderBuffer(deadline: .milliseconds(35))
    var scheduledReorderDeadline: ContinuousClock.Instant?
    var activeVideoFastPath: VideoFastPath?

    var activeConfiguration: NearaConnectionConfiguration?
    var activeGeneration: UUID?

    var transportLabel: String? {
        transportLabelLock.lock()
        defer { transportLabelLock.unlock() }
        return _transportLabel
    }

    // MARK: - Methods

    @discardableResult func activateSession(_ context: SessionContext) -> Bool {
        sessionFence.activate(context)
    }

    func installVideoFastPath(_ fastPath: VideoFastPath) {
        queue.async { [weak self] in
            self?.activeVideoFastPath = fastPath
        }
    }

    func revokeSession(_ context: SessionContext) {
        sessionFence.revoke(context)
        resetVideoOrderAfterSession()
    }

    func revokeAllSessions() {
        sessionFence.revokeAll()
        resetVideoOrderAfterSession()
    }

    @MainActor func connect(
        to host: String, port: UInt16, identity: SecIdentity, expectedHostFingerprint: Data,
        configuration: NearaConnectionConfiguration
    ) throws {
        guard let endpointPort = NWEndpoint.Port(rawValue: port), port != 0 else {
            throw NearaTransportError.invalidPort
        }

        try connect(
            to: .hostPort(host: NWEndpoint.Host(host), port: endpointPort), identity: identity,
            expectedHostFingerprint: expectedHostFingerprint, configuration: configuration)
    }

    @MainActor func connect(
        to endpoint: NWEndpoint, identity: SecIdentity, expectedHostFingerprint: Data,
        requiredInterface: NWInterface? = nil, configuration: NearaConnectionConfiguration
    ) throws {
        dispatchPrecondition(condition: .notOnQueue(queue))

        try queue.sync {
            guard self.group == nil, self.activeConfiguration == nil else {
                throw NearaTransportError.alreadyRunning
            }

            let parameters = try TLSConfiguration.quicClientParameters(
                identity: identity, expectedHostFingerprint: expectedHostFingerprint,
                requiredInterface: requiredInterface)

            let generation = sessionFence.beginTransport()

            self.activeGeneration = generation

            let group = NWConnectionGroup(with: NWMultiplexGroup(to: endpoint), using: parameters)

            let connectionID = UUID()

            self.group = group
            self.controlStream = nil
            self.inputStream = nil
            self.datagramFlow = nil
            self.activeVideoStreams.removeAll()

            self.connectionID = connectionID
            self.authenticatedConnectionID = nil
            self.controlFramer = StreamFramer()
            self.videoReorderBuffer.reset()
            self.scheduledReorderDeadline = nil

            self.videoEventBudget.close()

            self.videoEventBudget = VideoSubmissionBudget(limit: 16)
            self.videoDropMarkerSent = false

            self.activeConfiguration = configuration

            self.installGroupHandlers(
                on: group, connectionID: connectionID, generation: generation,
                expectedHostFingerprint: expectedHostFingerprint, configuration: configuration)

            self.startAuthenticationTimeout(generation: generation, connectionID: connectionID)

            group.start(queue: queue)
        }
    }

    func closeForFramerError(_ error: StreamFramerError, generation: UUID) {
        dispatchPrecondition(condition: .onQueue(queue))

        if case .unsupportedProtocolVersion(let peer) = error {
            closeCurrentTransport(
                generation: generation,
                reason: .unsupportedProtocolVersion(
                    peer: peer, local: StreamMessage.protocolVersion))
        } else {
            closeCurrentTransport(
                generation: generation, reason: .framingFailed(String(describing: error)))
        }
    }

    func closeCurrentTransport(generation: UUID, reason: NearaConnectionEvent.TerminationReason) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard
            TransportLifecyclePolicy.permitsTermination(
                generation: generation, activeGeneration: activeGeneration, fence: sessionFence)
        else { return }

        let configuration = activeConfiguration
        let oldConnectionID = connectionID

        let wasAuthenticated = authenticatedConnectionID != nil

        sessionFence.closeTransport(generation: generation)

        clearTransportState()

        if let configuration, let oldConnectionID {
            deliver(
                .terminated(
                    connectionID: oldConnectionID, wasAuthenticated: wasAuthenticated,
                    reason: reason), generation: generation, using: configuration)
        }
    }

    /// Revokes future authorized submissions and clears
    /// local transport state before returning.
    ///
    /// Must be called by the main-actor lifecycle owner.
    /// Does not emit a terminal event.
    ///
    /// Does not guarantee recall of already submitted bytes
    /// or completion of Network.framework cancellation.
    @MainActor func disconnect() {
        dispatchPrecondition(condition: .notOnQueue(queue))

        sessionFence.closeAllTransports()

        queue.sync {
            sessionFence.closeAllTransports()

            clearTransportState()
        }
    }

    func makeSessionWorkScope(_ context: SessionContext) -> SessionWorkScope? {
        guard sessionFence.isActive(context) else { return nil }

        return SessionWorkScope(context: context, fence: sessionFence)
    }
}
