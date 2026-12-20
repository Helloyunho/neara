//
//  HostController+Clipboard.swift
//  neara Server
//
//  Created by Helloyunho on 12/20/26.
//

import Foundation
import os

extension HostController {
    // MARK: - Methods

    /// Sends new Mac clipboard text to every iPad whose session holds `.clipboard`.
    func broadcastClipboard(_ text: String) {
        guard let payload = ClipboardText.payload(for: text) else { return }

        for peer in activeSessionPeers {
            guard let grant = peer.activeGrant, grant.grantedCapabilities.contains(.clipboard)
            else { continue }

            do {
                try sendSessionMessage(
                    .control(.hostClipboard, payload: payload), connectionID: peer.connectionID,
                    sessionID: grant.sessionID)
            } catch { NearaLog.session.warning("Clipboard could not be sent") }
        }
    }

    /// Sends the Mac's current clipboard once when a session starts with `.clipboard`.
    func sendCurrentClipboard(to peer: HostPeer) {
        guard let grant = peer.activeGrant, grant.grantedCapabilities.contains(.clipboard),
            let text = clipboard.currentText(), let payload = ClipboardText.payload(for: text)
        else { return }

        do {
            try sendSessionMessage(
                .control(.hostClipboard, payload: payload), connectionID: peer.connectionID,
                sessionID: grant.sessionID)
        } catch { NearaLog.session.warning("Initial clipboard could not be sent") }
    }

    func receiveClipboard(_ payload: Data) throws {
        guard let text = ClipboardText.text(from: payload) else {
            throw SessionAuthorizationError.invalidMessage
        }

        clipboard.write(text)
    }
}
