//
//  HostPeerTransport.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import Network

/// Per-peer QUIC transport state owned by `NearaServer` on its private queue.
final class HostPeerTransport {
    // MARK: - Types

    /// Control message queued while waiting for the client's control stream to appear.
    struct PendingControlMessage {
        let data: Data
        let sessionContext: SessionContext?
        let ticket: VideoSubmissionBudget.Ticket?
    }

    /// Video configuration held until the next video frame opens a unidirectional stream.
    struct PendingVideoConfiguration {
        let data: Data
        let sessionContext: SessionContext?
        let ticket: VideoSubmissionBudget.Ticket?
    }

    /// An in-flight per-frame video stream and the budget tickets it owns.
    struct OpenVideoStream {
        let connection: NWConnection
        let configTicket: VideoSubmissionBudget.Ticket?
        let frameTicket: VideoSubmissionBudget.Ticket?

        func finishTickets() {
            configTicket?.finish()
            frameTicket?.finish()
        }
    }

    // MARK: - Properties

    static let defaultVideoBudgetLimit = 8
    static let maximumPendingControlMessages = 64

    let connectionID: UUID
    let group: NWConnectionGroup
    let sessionFence: SessionFence
    let videoBudget: VideoSubmissionBudget
    let generation: UUID

    var controlStream: NWConnection?
    var inputStream: NWConnection?
    var datagramFlow: NWConnection?
    var incomingStreams: [ObjectIdentifier: NWConnection] = [:]

    /// Streams the iPad opened before this side finished checking its
    /// certificate; accepted once it has.
    var streamsAwaitingAuthentication: [NWConnection] = []

    var streamFramers: [ObjectIdentifier: (StreamFramer, MessageLane?)] = [:]
    var pendingControlMessages: [PendingControlMessage] = []
    var openVideoStreams: [ObjectIdentifier: OpenVideoStream] = [:]

    var pendingVideoConfiguration: PendingVideoConfiguration?
    var droppedAudioDatagrams: UInt64 = 0

    var isAuthenticated = false
    var peerFingerprint: Data?

    var authenticationDeadline: ContinuousClock.Instant?
    var authenticationTimeoutTask: Task<Void, Never>?

    // MARK: - Initialization

    init(
        connectionID: UUID = UUID(), group: NWConnectionGroup,
        videoBudgetLimit: Int = HostPeerTransport.defaultVideoBudgetLimit
    ) {
        let fence = SessionFence()
        self.connectionID = connectionID
        self.group = group
        self.sessionFence = fence
        self.videoBudget = VideoSubmissionBudget(limit: videoBudgetLimit)
        self.generation = fence.beginTransport()
    }

    // MARK: - Methods

    func clearAuthenticationTimeout() {
        authenticationTimeoutTask?.cancel()
        authenticationTimeoutTask = nil
        authenticationDeadline = nil
    }

    /// Replaces any pending video configuration, finishing the older ticket first.
    func storePendingVideoConfiguration(
        data: Data, sessionContext: SessionContext?, ticket: VideoSubmissionBudget.Ticket?
    ) {
        pendingVideoConfiguration?.ticket?.finish()
        pendingVideoConfiguration = PendingVideoConfiguration(
            data: data, sessionContext: sessionContext, ticket: ticket)
    }

    /// Consumes the pending video configuration if it belongs to `sessionContext`.
    /// Any configuration left over from a different session is discarded and its ticket finished.
    func takePendingVideoConfiguration(matching sessionContext: SessionContext?)
        -> PendingVideoConfiguration?
    {
        guard let pending = pendingVideoConfiguration else { return nil }

        pendingVideoConfiguration = nil

        guard pending.sessionContext == sessionContext else {
            pending.ticket?.finish()
            return nil
        }

        return pending
    }

    /// Cancels all in-flight per-frame video streams and finishes their tickets.
    func cancelOpenVideoStreams() {
        let streams = openVideoStreams
        openVideoStreams.removeAll()

        for entry in streams.values {
            entry.finishTickets()
            entry.connection.stateUpdateHandler = nil
            entry.connection.cancel()
        }
    }

    func close() {
        clearAuthenticationTimeout()
        sessionFence.closeTransport(generation: generation)
        videoBudget.close()

        let queuedControl = pendingControlMessages
        pendingControlMessages.removeAll()
        for message in queuedControl { message.ticket?.finish() }

        pendingVideoConfiguration?.ticket?.finish()
        pendingVideoConfiguration = nil

        cancelOpenVideoStreams()

        for stream in streamsAwaitingAuthentication { stream.cancel() }
        streamsAwaitingAuthentication.removeAll()

        let streams = incomingStreams
        incomingStreams.removeAll()
        streamFramers.removeAll()
        for stream in streams.values {
            stream.stateUpdateHandler = nil
            stream.cancel()
        }

        if let control = controlStream {
            control.stateUpdateHandler = nil
            control.cancel()
            controlStream = nil
        }

        if let input = inputStream {
            input.stateUpdateHandler = nil
            input.cancel()
            inputStream = nil
        }

        if let datagram = datagramFlow {
            datagram.stateUpdateHandler = nil
            datagram.cancel()
            datagramFlow = nil
        }

        group.newConnectionHandler = nil
        group.cancel()
    }
}
