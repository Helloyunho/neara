//
//  HostController+FileTransfer.swift
//  neara Server
//
//  Created by Helloyunho on 12/20/26.
//

import Foundation
import os

extension HostController {
    // MARK: - Methods

    /// Handles a file message from an iPad whose session holds `.fileTransfer`.
    /// The gate already checked the permission and the size of the payload.
    func receiveFileMessage(_ message: StreamMessage, for peer: HostPeer) throws {
        guard let grant = peer.activeGrant else { throw SessionAuthorizationError.invalidState }

        let status: FileStatus?

        switch message.type {
        case .fileOffer:
            status = peer.fileReceiver.receive(try FileOffer.deserialize(message.payload))

        case .fileChunk:
            guard let chunk = FileChunk.deserialize(message.payload) else {
                throw SessionAuthorizationError.invalidMessage
            }

            status = peer.fileReceiver.receive(chunk)

        case .fileCancel:
            peer.fileReceiver.cancel(try FileCancel.deserialize(message.payload).transferID)
            status = nil

        default: throw SessionAuthorizationError.invalidMessage
        }

        guard let status else { return }

        try sendSessionMessage(
            .control(.fileStatus, payload: try status.serialize()),
            connectionID: peer.connectionID, sessionID: grant.sessionID)
    }

    /// Sends one or more local files from the Mac to a connected iPad.
    func sendFiles(_ urls: [URL], to peer: HostPeer) {
        guard !urls.isEmpty, let grant = peer.activeGrant,
            grant.grantedCapabilities.contains(.fileTransfer)
        else { return }

        let sender: HostFileSender
        if let existing = peer.fileSender {
            sender = existing
        } else {
            let connectionID = peer.connectionID
            let sessionID = grant.sessionID
            let created = HostFileSender { [weak self, weak peer] type, payload in
                guard let self, let peer, self.peers[connectionID] === peer,
                    peer.activeGrant?.sessionID == sessionID
                else { return false }

                do {
                    try self.sendSessionMessage(
                        .control(type, payload: payload), connectionID: connectionID,
                        sessionID: sessionID)
                    return true
                } catch { return false }
            }
            peer.fileSender = created
            sender = created
        }

        sender.add(urls)
    }

    func receiveClientFileStatus(_ payload: Data, for peer: HostPeer) throws {
        peer.fileSender?.handle(try FileStatus.deserialize(payload))
    }
}
