//
//  NearaServer.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation
import Network
import Security
import os

final class NearaServer {
    // MARK: - Private Properties

    private let fenceLock = NSLock()

    private var peerFences: [UUID: SessionFence] = [:]

    private var listener: NWListener?
    var peers: [UUID: HostPeerTransport] = [:]

    private var activeConfiguration: NearaServerConfiguration?
    var activeGeneration: UUID?

    // MARK: - Private Methods

    private func peerFence(for connectionID: UUID) -> SessionFence? {
        fenceLock.lock()
        defer { fenceLock.unlock() }
        return peerFences[connectionID]
    }

    private func removePeerFence(for connectionID: UUID) {
        fenceLock.lock()
        peerFences.removeValue(forKey: connectionID)
        fenceLock.unlock()
    }

    private func closeAllPeerFences() {
        fenceLock.lock()
        let fences = Array(peerFences.values)
        fenceLock.unlock()

        for fence in fences { fence.closeAllTransports() }
    }

    private func clearAllPeerFences() {
        fenceLock.lock()
        let fences = Array(peerFences.values)
        peerFences.removeAll()
        fenceLock.unlock()

        for fence in fences { fence.closeAllTransports() }
    }

    private func installListenerHandlers(
        on listener: NWListener, generation: UUID, configuration: NearaServerConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        listener.stateUpdateHandler = { [weak self, weak listener] state in

            guard let self, let listener, self.listener === listener,
                self.serverFence.isCurrentTransport(generation)
            else { return }

            switch state {
            case .ready:
                NearaLog.network.info("Listener ready")

                self.deliverServerEvent(
                    .listenerReady, serverGeneration: generation, using: configuration)

            case .failed(let error):
                self.closeAllTransports(
                    generation: generation, reason: .listenerFailed(String(describing: error)))

            case .cancelled: self.closeAllTransports(generation: generation, reason: .cancelled)

            default: break
            }
        }

        listener.newConnectionGroupHandler = { [weak self, weak listener] newGroup in

            guard let self, let listener, self.listener === listener,
                self.serverFence.isCurrentTransport(generation)
            else {
                newGroup.cancel()
                return
            }

            self.accept(newGroup, serverGeneration: generation, configuration: configuration)
        }
    }

    private func deliverServerEvent(
        _ event: NearaServerEvent, serverGeneration: UUID,
        using configuration: NearaServerConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        let fence = serverFence

        DispatchQueue.main.async {
            let isTerminal: Bool

            if case .terminated = event { isTerminal = true } else { isTerminal = false }

            guard
                TransportLifecyclePolicy.permitsEventDelivery(
                    isTerminal: isTerminal, generation: serverGeneration, fence: fence)
            else {
                NearaLog.network.debug("Discarded obsolete event")

                return
            }

            configuration.onEvent(event)
        }
    }

    private func clearTransportState() {
        dispatchPrecondition(condition: .onQueue(queue))

        let oldListener = listener
        let oldPeers = peers

        listener = nil
        peers.removeAll()
        clearAllPeerFences()

        allowedClientFingerprintsProvider = nil
        bonjourHostFingerprint = nil
        bonjourServiceName = nil

        activeConfiguration = nil
        activeGeneration = nil

        oldListener?.newConnectionGroupHandler = nil
        oldListener?.stateUpdateHandler = nil
        oldListener?.cancel()

        for peer in oldPeers.values { peer.close() }
    }

    private func closeAllTransports(generation: UUID, reason: NearaServerEvent.TerminationReason) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard
            TransportLifecyclePolicy.permitsTermination(
                generation: generation, activeGeneration: activeGeneration, fence: serverFence)
        else { return }

        let configuration = activeConfiguration
        let existingPeers = Array(peers.values)

        serverFence.closeTransport(generation: generation)

        clearTransportState()

        if let configuration {
            for peer in existingPeers {
                deliverPeerEvent(
                    .terminated(
                        connectionID: peer.connectionID, wasAuthenticated: peer.isAuthenticated,
                        reason: reason), serverGeneration: generation,
                    peerGeneration: peer.generation, peerFence: peer.sessionFence,
                    using: configuration)
            }

            deliverServerEvent(
                .terminated(connectionID: nil, wasAuthenticated: false, reason: reason),
                serverGeneration: generation, using: configuration)
        }
    }

    // MARK: - Properties

    static let maximumUnauthenticatedPeers = 12
    static let maximumAuthenticatedPeers = 8
    static let maximumIncomingStreamsPerPeer = 8
    /// Room for a file chunk; every other message type has a smaller limit
    /// of its own in `SessionMessagePolicy`.
    static let maximumIncomingPayloadSize = 64 * 1024

    /// How long a finished frame stream stays open before it is closed.
    static let videoStreamLinger: DispatchTimeInterval = .seconds(2)

    static let maximumStreamsAwaitingAuthentication = 4

    let queue = DispatchQueue(label: "neara.network.server")
    let serverFence = SessionFence()

    var allowedClientFingerprintsProvider: (@Sendable () -> Set<Data>)?
    private var bonjourHostFingerprint: Data?
    private var bonjourServiceName: String?

    // MARK: - Methods

    func registerPeerFence(_ fence: SessionFence, for connectionID: UUID) {
        fenceLock.lock()
        peerFences[connectionID] = fence
        fenceLock.unlock()
    }

    func deliverPeerEvent(
        _ event: NearaServerEvent, serverGeneration: UUID, peerGeneration: UUID,
        peerFence: SessionFence, using configuration: NearaServerConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        let serverFence = self.serverFence

        DispatchQueue.main.async {
            let isTerminal: Bool

            if case .terminated = event { isTerminal = true } else { isTerminal = false }

            let permitted: Bool

            if isTerminal {
                permitted = true
            } else {
                permitted =
                    TransportLifecyclePolicy.permitsEventDelivery(
                        isTerminal: false, generation: serverGeneration, fence: serverFence)
                    && TransportLifecyclePolicy.permitsEventDelivery(
                        isTerminal: false, generation: peerGeneration, fence: peerFence)
            }

            guard permitted else {
                NearaLog.network.debug("Discarded obsolete event")

                return
            }

            configuration.onEvent(event)
        }
    }

    @discardableResult func activateSession(_ context: SessionContext) -> Bool {
        guard let fence = peerFence(for: context.connectionID) else { return false }

        return fence.activate(context)
    }

    func revokeSession(_ context: SessionContext) {
        peerFence(for: context.connectionID)?.revoke(context)
    }

    func revokeAllSessions() {
        fenceLock.lock()
        let fences = Array(peerFences.values)
        fenceLock.unlock()

        for fence in fences { fence.revokeAll() }
    }

    func makeSessionWorkScope(_ context: SessionContext) -> SessionWorkScope? {
        guard let fence = peerFence(for: context.connectionID), fence.isActive(context) else {
            return nil
        }

        return SessionWorkScope(context: context, fence: fence)
    }

    func close(connectionID: UUID, reason: NearaServerEvent.TerminationReason = .cancelled) {
        queue.async { [weak self] in
            guard let self, let peer = self.peers[connectionID] else { return }

            self.closePeer(connectionID: connectionID, generation: peer.generation, reason: reason)
        }
    }

    @MainActor func start(
        port: UInt16, identity: SecIdentity, expectedClientFingerprint: Data,
        configuration: NearaServerConfiguration
    ) throws {
        try start(
            port: port, identity: identity,
            allowedClientFingerprints: { [expectedClientFingerprint] }, configuration: configuration
        )
    }

    @MainActor func start(
        port: UInt16, identity: SecIdentity,
        allowedClientFingerprints: @escaping @Sendable () -> Set<Data>,
        configuration: NearaServerConfiguration
    ) throws {
        dispatchPrecondition(condition: .notOnQueue(queue))

        var bonjourService: NWListener.Service?
        var bonjourLogDescription: String?
        var localBonjourHostFingerprint: Data?
        var localBonjourServiceName: String?

        if configuration.advertisesBonjourService {
            let certificate = try DeviceIdentityStore.certificate(from: identity)
            let hostFingerprint = TLSConfiguration.fingerprint(of: certificate)
            let serviceName = Host.current().localizedName
            localBonjourHostFingerprint = hostFingerprint
            localBonjourServiceName = serviceName

            if let txt = NearaServiceTXT(
                fingerprint: hostFingerprint, protocolVersion: StreamMessage.protocolVersion,
                doorbellPort: configuration.doorbellPort)
            {
                bonjourService = NWListener.Service(
                    name: serviceName, type: NearaServiceTXT.serviceType, txtRecord: txt.txtRecord)
                bonjourLogDescription =
                    "\(serviceName ?? "(default)") as \(NearaServiceTXT.serviceType) "
                    + "fp=\(txt.fingerprintPrefixHex) v=\(txt.protocolVersion)"
                    + (txt.doorbellPort.map { " d=\($0)" } ?? "")
            }
        }

        try queue.sync {
            guard self.listener == nil, self.peers.isEmpty, self.activeConfiguration == nil else {
                throw NearaTransportError.alreadyRunning
            }

            guard let endpointPort = NWEndpoint.Port(rawValue: port), port != 0 else {
                throw NearaTransportError.invalidPort
            }

            let parameters = try TLSConfiguration.quicServerParameters(
                identity: identity, allowedClientFingerprints: allowedClientFingerprints)

            let listener = try NWListener(using: parameters, on: endpointPort)

            if let bonjourService {
                listener.service = bonjourService

                if let bonjourLogDescription {
                    NearaLog.network.info("Bonjour: advertising \(bonjourLogDescription)")
                }
            }

            let generation = serverFence.beginTransport()

            self.activeGeneration = generation
            self.activeConfiguration = configuration
            self.allowedClientFingerprintsProvider = allowedClientFingerprints
            self.bonjourHostFingerprint = localBonjourHostFingerprint
            self.bonjourServiceName = localBonjourServiceName

            self.installListenerHandlers(
                on: listener, generation: generation, configuration: configuration)

            self.listener = listener

            listener.start(queue: queue)
        }
    }

    @MainActor func updateBonjourDoorbellPort(_ port: UInt16?) {
        dispatchPrecondition(condition: .notOnQueue(queue))

        queue.sync {
            guard let listener, let configuration = activeConfiguration,
                configuration.advertisesBonjourService,
                let hostFingerprint = bonjourHostFingerprint,
                let txt = NearaServiceTXT(
                    fingerprint: hostFingerprint, protocolVersion: StreamMessage.protocolVersion,
                    doorbellPort: port)
            else { return }

            listener.service = NWListener.Service(
                name: bonjourServiceName, type: NearaServiceTXT.serviceType,
                txtRecord: txt.txtRecord)

            NearaLog.network.info(
                "Bonjour: updated advertisement: \(self.bonjourServiceName ?? "(default)") fp=\(txt.fingerprintPrefixHex, privacy: .public) v=\(txt.protocolVersion, privacy: .public) d=\(port.map(String.init) ?? "none", privacy: .public)"
            )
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
    @MainActor func stop() {
        dispatchPrecondition(condition: .notOnQueue(queue))

        serverFence.closeAllTransports()
        closeAllPeerFences()

        queue.sync {
            serverFence.closeAllTransports()

            clearTransportState()
        }
    }

    func closePeer(connectionID: UUID, generation: UUID, reason: NearaServerEvent.TerminationReason)
    {
        dispatchPrecondition(condition: .onQueue(queue))

        guard let peer = peers[connectionID],
            TransportLifecyclePolicy.permitsTermination(
                generation: generation, activeGeneration: peer.generation, fence: peer.sessionFence)
        else { return }

        let configuration = activeConfiguration
        let serverGeneration = activeGeneration
        let wasAuthenticated = peer.isAuthenticated
        let peerFence = peer.sessionFence
        let peerGeneration = peer.generation

        peers.removeValue(forKey: connectionID)
        removePeerFence(for: connectionID)

        peer.close()

        if let configuration, let serverGeneration {
            deliverPeerEvent(
                .terminated(
                    connectionID: connectionID, wasAuthenticated: wasAuthenticated, reason: reason),
                serverGeneration: serverGeneration, peerGeneration: peerGeneration,
                peerFence: peerFence, using: configuration)
        }
    }

    func enqueueSendFailure(
        _ error: NWError, group: NWConnectionGroup, connectionID: UUID, peerGeneration: UUID
    ) {
        let description = String(describing: error)

        queue.async { [weak self, weak group] in
            guard let self, let group, let peer = self.peers[connectionID], peer.group === group
            else { return }

            guard
                TransportLifecyclePolicy.ownsConnectionFailure(
                    generation: peerGeneration,

                    activeGeneration: peer.generation,

                    failedConnectionID: connectionID,

                    activeConnectionID: peer.connectionID,

                    fence: peer.sessionFence)
            else { return }

            NearaLog.network.error("Send failed: \(description, privacy: .public)")

            self.closePeer(
                connectionID: connectionID, generation: peerGeneration,
                reason: .sendFailed(description))
        }
    }
}
