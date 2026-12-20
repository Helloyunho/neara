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
}
