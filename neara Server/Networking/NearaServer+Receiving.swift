//
//  NearaServer+Receiving.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Network
import Security
import os

extension NearaServer {
    // MARK: - Private Methods

    private func acceptIncomingStream(
        _ stream: NWConnection, for peer: HostPeerTransport, serverGeneration: UUID,
        configuration: NearaServerConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard peer.incomingStreams.count < Self.maximumIncomingStreamsPerPeer else {
            stream.cancel()
            closePeer(
                connectionID: peer.connectionID, generation: peer.generation,
                reason: .framingFailed("too many incoming streams"))
            return
        }

        let streamID = ObjectIdentifier(stream)
        peer.incomingStreams[streamID] = stream
        peer.streamFramers[streamID] = (
            StreamFramer(maxPayloadSize: Self.maximumIncomingPayloadSize), nil
        )

        stream.start(queue: queue)

        receive(
            on: stream, from: peer, serverGeneration: serverGeneration, configuration: configuration
        )
    }

    /// Reads the iPad's microphone datagrams. Anything that is not a
    /// microphone frame is dropped: datagrams are lossy by nature, so one
    /// bad packet is not worth the transport.
    private func receiveMicrophoneDatagram(
        from datagramFlow: NWConnection, for peer: HostPeerTransport, serverGeneration: UUID,
        configuration: NearaServerConfiguration
    ) {
        let connectionID = peer.connectionID
        let peerGeneration = peer.generation
        let peerFence = peer.sessionFence

        datagramFlow.receiveMessage {
            [weak self, weak group = peer.group, weak datagramFlow] data, _, _, error in
            guard let self, let group, let datagramFlow, let current = self.peers[connectionID],
                current.group === group, current.datagramFlow === datagramFlow,
                current.isAuthenticated, self.serverFence.isCurrentTransport(serverGeneration),
                current.sessionFence.isCurrentTransport(peerGeneration)
            else { return }

            if let data, !data.isEmpty,
                let message = try? StreamFramer.decodeSingle(data), message.type == .microphoneFrame
            {
                self.deliverPeerEvent(
                    .message(message, connectionID: connectionID),
                    serverGeneration: serverGeneration, peerGeneration: peerGeneration,
                    peerFence: peerFence, using: configuration)
            }

            if error != nil { return }

            self.receiveMicrophoneDatagram(
                from: datagramFlow, for: current, serverGeneration: serverGeneration,
                configuration: configuration)
        }
    }

    private func receive(
        on stream: NWConnection, from peer: HostPeerTransport, serverGeneration: UUID,
        configuration: NearaServerConfiguration
    ) {
        let connectionID = peer.connectionID
        let peerGeneration = peer.generation
        let peerFence = peer.sessionFence
        let streamID = ObjectIdentifier(stream)

        stream.receive(minimumIncompleteLength: 1, maximumLength: StreamMessage.receiveChunkSize) {
            [weak self, weak group = peer.group, weak stream] data, _, isComplete, error in

            guard let self, let group, let stream, let current = self.peers[connectionID],
                current.group === group, current.isAuthenticated,
                self.serverFence.isCurrentTransport(serverGeneration),
                current.sessionFence.isCurrentTransport(peerGeneration),
                var streamState = current.streamFramers[streamID]
            else { return }

            do {
                if let data, !data.isEmpty {
                    let messages = try streamState.0.feed(data)

                    for message in messages {
                        guard self.serverFence.isCurrentTransport(serverGeneration),
                            current.sessionFence.isCurrentTransport(peerGeneration)
                        else { return }

                        let lane = MessageLane(message.type)

                        guard lane == .control || lane == .input else {
                            self.closePeer(
                                connectionID: connectionID, generation: peerGeneration,
                                reason: .framingFailed("lane mismatch"))
                            return
                        }

                        if let assignedLane = streamState.1 {
                            guard lane == assignedLane else {
                                self.closePeer(
                                    connectionID: connectionID, generation: peerGeneration,
                                    reason: .framingFailed("lane mismatch"))
                                return
                            }
                        } else {
                            if lane == .control {
                                // Only one bidirectional control stream is allowed per peer.
                                guard current.controlStream == nil,
                                    let quicMetadata = stream.metadata(
                                        definition: NWProtocolQUIC.definition)
                                        as? NWProtocolQUIC.Metadata,
                                    quicMetadata.streamIdentifier & 0x2 == 0
                                else {
                                    self.closePeer(
                                        connectionID: connectionID, generation: peerGeneration,
                                        reason: .framingFailed("lane mismatch"))
                                    return
                                }

                                streamState.1 = .control
                                current.streamFramers[streamID] = streamState
                                current.controlStream = stream

                                self.flushPendingControlMessages(on: stream, for: current)
                            } else {
                                // Only one unidirectional input stream is allowed per peer.
                                guard current.inputStream == nil,
                                    let quicMetadata = stream.metadata(
                                        definition: NWProtocolQUIC.definition)
                                        as? NWProtocolQUIC.Metadata,
                                    quicMetadata.streamIdentifier & 0x2 != 0
                                else {
                                    self.closePeer(
                                        connectionID: connectionID, generation: peerGeneration,
                                        reason: .framingFailed("lane mismatch"))
                                    return
                                }

                                streamState.1 = .input
                                current.streamFramers[streamID] = streamState
                                current.inputStream = stream
                            }
                        }

                        if message.type == .requestKeyframe { current.cancelOpenVideoStreams() }

                        self.deliverPeerEvent(
                            .message(message, connectionID: connectionID),
                            serverGeneration: serverGeneration, peerGeneration: peerGeneration,
                            peerFence: peerFence, using: configuration)
                    }
                }

            } catch let error as StreamFramerError {
                if case .unsupportedProtocolVersion(let peerVersion) = error {
                    self.closePeer(
                        connectionID: connectionID, generation: peerGeneration,
                        reason: .unsupportedProtocolVersion(
                            peer: peerVersion, local: StreamMessage.protocolVersion))
                } else {
                    self.closePeer(
                        connectionID: connectionID, generation: peerGeneration,
                        reason: .framingFailed(String(describing: error)))
                }

                return
            } catch {
                self.closePeer(
                    connectionID: connectionID, generation: peerGeneration,
                    reason: .framingFailed(String(describing: error)))

                return
            }

            if let error {
                self.closePeer(
                    connectionID: connectionID, generation: peerGeneration,
                    reason: .receiveFailed(String(describing: error)))

                return
            }

            if isComplete {
                do {
                    try streamState.0.finish()

                    self.closePeer(
                        connectionID: connectionID, generation: peerGeneration, reason: .endOfStream
                    )

                } catch {
                    self.closePeer(
                        connectionID: connectionID, generation: peerGeneration,
                        reason: .truncatedStream(String(describing: error)))
                }

                return
            }

            self.receive(
                on: stream, from: current, serverGeneration: serverGeneration,
                configuration: configuration)
        }
    }

    private func startAuthenticationTimeout(for peer: HostPeerTransport, serverGeneration: UUID) {
        dispatchPrecondition(condition: .onQueue(queue))

        peer.clearAuthenticationTimeout()

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        let connectionID = peer.connectionID
        let peerGeneration = peer.generation

        peer.authenticationDeadline = deadline

        peer.authenticationTimeoutTask = Task { [weak self] in
            do { try await clock.sleep(until: deadline) } catch { return }

            guard !Task.isCancelled else { return }

            self?.enqueueAuthenticationTimeout(
                serverGeneration: serverGeneration, peerGeneration: peerGeneration,
                connectionID: connectionID, deadline: deadline)
        }
    }

    private func enqueueAuthenticationTimeout(
        serverGeneration: UUID, peerGeneration: UUID, connectionID: UUID,
        deadline: ContinuousClock.Instant
    ) {
        queue.async { [weak self] in
            guard let self, self.serverFence.isCurrentTransport(serverGeneration),
                let peer = self.peers[connectionID]
            else { return }

            guard
                TransportLifecyclePolicy.shouldExpireAuthentication(
                    now: ContinuousClock().now,
                    scheduledDeadline: deadline, activeDeadline: peer.authenticationDeadline,
                    scheduledConnectionID: connectionID, activeConnectionID: peer.connectionID,
                    authenticatedConnectionID: peer.isAuthenticated ? peer.connectionID : nil,
                    generation: peerGeneration, fence: peer.sessionFence)
            else { return }

            NearaLog.network.warning("Authentication timed out")

            self.closePeer(
                connectionID: connectionID, generation: peerGeneration,
                reason: .authenticationTimedOut)
        }
    }

    // MARK: - Methods

    func accept(
        _ group: NWConnectionGroup, serverGeneration: UUID, configuration: NearaServerConfiguration
    ) {
        dispatchPrecondition(condition: .onQueue(queue))

        guard serverFence.isCurrentTransport(serverGeneration) else {
            group.cancel()
            return
        }

        let unauthenticatedCount = peers.values.filter { !$0.isAuthenticated }.count
        let authenticatedCount = peers.values.filter { $0.isAuthenticated }.count

        guard unauthenticatedCount < Self.maximumUnauthenticatedPeers,
            authenticatedCount < Self.maximumAuthenticatedPeers
        else {
            group.cancel()
            return
        }

        let peer = HostPeerTransport(group: group)
        let connectionID = peer.connectionID
        let peerGeneration = peer.generation
        let peerFence = peer.sessionFence

        peers[connectionID] = peer
        registerPeerFence(peerFence, for: connectionID)

        group.stateUpdateHandler = { [weak self, weak group] state in
            guard let self, let group, let current = self.peers[connectionID],
                current.group === group, self.serverFence.isCurrentTransport(serverGeneration),
                current.sessionFence.isCurrentTransport(peerGeneration)
            else { return }

            NearaLog.network.debug(
                "Host connection state: \(String(describing: state), privacy: .public)")

            switch state {
            case .ready:
                guard !current.isAuthenticated else { return }

                guard
                    TransportLifecyclePolicy.permitsAuthentication(
                        now: ContinuousClock().now, deadline: current.authenticationDeadline)
                else {
                    self.closePeer(
                        connectionID: connectionID, generation: peerGeneration,
                        reason: .authenticationTimedOut)
                    return
                }

                guard let allowedProvider = self.allowedClientFingerprintsProvider,
                    let quicMetadata = group.metadata(definition: NWProtocolQUIC.definition)
                        as? NWProtocolQUIC.Metadata,
                    let verifiedFingerprint = TLSConfiguration.verifiedPeerFingerprint(
                        from: quicMetadata.securityProtocolMetadata,
                        allowedFingerprints: allowedProvider(), expectedRole: .client)
                else {
                    self.closePeer(
                        connectionID: connectionID, generation: peerGeneration,
                        reason: .connectionFailed("TLS peer certificate verification failed"))
                    return
                }

                let currentAuthenticatedCount = self.peers.values.filter { $0.isAuthenticated }
                    .count

                guard currentAuthenticatedCount < Self.maximumAuthenticatedPeers else {
                    self.closePeer(
                        connectionID: connectionID, generation: peerGeneration, reason: .cancelled)
                    return
                }

                guard current.sessionFence.bindConnection(connectionID, generation: peerGeneration)
                else {
                    self.closePeer(
                        connectionID: connectionID, generation: peerGeneration, reason: .cancelled)
                    return
                }

                quicMetadata.keepAlive = .seconds(Int(TLSConfiguration.sessionKeepaliveInterval))

                current.isAuthenticated = true
                current.peerFingerprint = verifiedFingerprint

                current.clearAuthenticationTimeout()

                if let datagramFlow = group.extract(
                    connectionTo: nil, using: TLSConfiguration.sessionQUICOptions(datagram: true))
                {
                    current.datagramFlow = datagramFlow
                    datagramFlow.start(queue: self.queue)

                    self.receiveMicrophoneDatagram(
                        from: datagramFlow, for: current, serverGeneration: serverGeneration,
                        configuration: configuration)
                }

                NearaLog.network.info("Mutual TLS established")

                self.deliverPeerEvent(
                    .authenticated(
                        connectionID: connectionID, peerFingerprint: verifiedFingerprint),
                    serverGeneration: serverGeneration, peerGeneration: peerGeneration,
                    peerFence: peerFence, using: configuration)

                let earlyStreams = current.streamsAwaitingAuthentication
                current.streamsAwaitingAuthentication.removeAll()

                for stream in earlyStreams {
                    self.acceptIncomingStream(
                        stream, for: current, serverGeneration: serverGeneration,
                        configuration: configuration)
                }

                if configuration.sendsInitialDiagnostic {
                    let message = StreamMessage(
                        type: .diagnostic, flags: [], sequenceNumber: 0, timestamp: 0,
                        payload: Data("Hello, little Nearling!".utf8))

                    self.send(message.serialize(), on: connectionID)
                }

            case .failed(let error):
                self.closePeer(
                    connectionID: connectionID, generation: peerGeneration,
                    reason: .connectionFailed(String(describing: error)))

            case .cancelled:
                self.closePeer(
                    connectionID: connectionID, generation: peerGeneration, reason: .cancelled)

            default: break
            }
        }

        group.newConnectionHandler = { [weak self, weak group] stream in
            guard let self, let group, let current = self.peers[connectionID],
                current.group === group, self.serverFence.isCurrentTransport(serverGeneration),
                current.sessionFence.isCurrentTransport(peerGeneration)
            else {
                stream.cancel()
                return
            }

            guard current.isAuthenticated else {
                // The group's ready callback may not have run yet.
                guard
                    current.streamsAwaitingAuthentication.count
                        < Self.maximumStreamsAwaitingAuthentication
                else {
                    stream.cancel()
                    self.closePeer(
                        connectionID: connectionID, generation: peerGeneration,
                        reason: .framingFailed("too many streams before authentication"))
                    return
                }

                current.streamsAwaitingAuthentication.append(stream)
                return
            }

            self.acceptIncomingStream(
                stream, for: current, serverGeneration: serverGeneration,
                configuration: configuration)
        }

        startAuthenticationTimeout(for: peer, serverGeneration: serverGeneration)

        group.start(queue: queue)
    }
}
