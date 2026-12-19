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

    func receiveClipboard(_ payload: Data) throws {
        guard let text = ClipboardText.text(from: payload) else {
            throw SessionAuthorizationError.invalidMessage
        }

        clipboard.write(text)
    }
}
