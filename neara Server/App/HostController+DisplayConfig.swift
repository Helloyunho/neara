//
//  HostController+DisplayConfig.swift
//  neara Server
//
//  Created by Helloyunho on 12/5/26.
//

import Foundation
import os

extension HostController {
    func applyHostMaximumBitRate(_ maximumBitRate: Int) {
        guard trustOperationsAvailable else { return }

        for peer in activeSessionPeers {
            guard peer.isVerified, let grant = peer.activeGrant, let session = peer.session,
                session.context.connectionID == peer.connectionID,
                session.context.sessionID == grant.sessionID,
                let applied = session.applyHostBitrateCeiling(maximumBitRate)
            else { continue }

            do {
                try sendDisplayConfigurationApplied(applied, for: peer, sessionID: grant.sessionID)
            } catch {
                NearaLog.display.error(
                    "Failed to notify client of bitrate ceiling: \(String(describing: error), privacy: .public)"
                )
            }
        }
    }

    func restoreAllPrivacyCurtains() {
        for peer in peers.values { peer.session?.privacyCurtain.restore() }
    }

    func handleScreenParametersChanged() {
        guard trustOperationsAvailable else { return }

        let displays = SessionDisplay.mirrorableDisplays()

        for peer in activeSessionPeers {
            guard peer.isVerified, let grant = peer.activeGrant, let session = peer.session,
                session.context.connectionID == peer.connectionID,
                session.context.sessionID == grant.sessionID,
                let applied = session.handleScreenParametersChanged(mirrorDisplays: displays)
            else { continue }

            do {
                try sendDisplayConfigurationApplied(applied, for: peer, sessionID: grant.sessionID)
            } catch {
                NearaLog.display.error(
                    "Failed to notify client of display list change: \(String(describing: error), privacy: .public)"
                )
            }
        }
    }

    func receiveDisplayConfigurationRequest(_ payload: Data, for peer: HostPeer) throws {
        let connectionID = peer.connectionID

        guard peers[connectionID] === peer, peer.isVerified,
            case .authorized(let authorizedConnectionID, let grant) = peer.sessionAuthorizer.state,
            authorizedConnectionID == connectionID, let session = peer.session,
            session.context.connectionID == connectionID,
            session.context.sessionID == grant.sessionID, !session.isEnded
        else { throw SessionAuthorizationError.invalidState }

        let request = try DisplayConfigurationRequest.deserialize(payload)

        do {
            _ = try DisplayModeCalculator.bestMode(
                pointWidth: request.pointWidth, pointHeight: request.pointHeight,
                requested: request.scale)
        } catch { throw SessionAuthorizationError.invalidMessage }

        peer.pendingDisplayConfigurationRequest = request

        guard peer.displayConfigurationTask == nil else { return }

        let sessionID = grant.sessionID
        let taskID = UUID()
        peer.displayConfigurationTaskID = taskID
        peer.displayConfigurationTask = Task { @MainActor [weak self, weak peer] in
            defer {
                if let peer, peer.displayConfigurationTaskID == taskID {
                    peer.displayConfigurationTask = nil
                    peer.displayConfigurationTaskID = nil
                }
            }

            while let self, let peer, !Task.isCancelled,
                let nextRequest = peer.pendingDisplayConfigurationRequest
            {
                peer.pendingDisplayConfigurationRequest = nil

                guard self.peers[connectionID] === peer, peer.session === session, !session.isEnded
                else { return }

                if !session.isStarted {
                    await self.prepareHostForSessionStart(session)

                    guard !Task.isCancelled, self.peers[connectionID] === peer,
                        peer.session === session, !session.isEnded
                    else { return }
                }

                do {
                    let applied = try await session.applyDisplayConfiguration(nextRequest)

                    guard !Task.isCancelled, self.trustOperationsAvailable,
                        self.peers[connectionID] === peer, peer.isVerified,
                        peer.session === session, !session.isEnded,
                        case .authorized(let authorizedConnectionID, let currentGrant) = peer
                            .sessionAuthorizer.state, authorizedConnectionID == connectionID,
                        currentGrant.sessionID == sessionID
                    else { return }

                    try self.sendDisplayConfigurationApplied(
                        applied, for: peer, sessionID: sessionID)
                } catch is CancellationError { return } catch HostSessionError.sessionEnded {
                    return
                } catch {
                    guard self.peers[connectionID] === peer, peer.session === session,
                        !session.isEnded
                    else { return }

                    NearaLog.display.error(
                        "Configuration failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }

    func sendDisplayConfigurationApplied(
        _ applied: DisplayConfigurationApplied, for peer: HostPeer, sessionID: UUID
    ) throws {
        try applied.validate()
        let payload = try applied.serialize()
        let message = StreamMessage.control(.displayConfigurationApplied, payload: payload)
        try sendSessionMessage(message, connectionID: peer.connectionID, sessionID: sessionID)
    }
}
