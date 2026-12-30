//
//  ClientController+DisplayConfig.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import CoreGraphics
import Foundation
import UIKit
import os

extension ClientController {

    // MARK: - Private Properties

    private static let defaultDisplayPointSize = CGSize(width: 1376, height: 1032)

    // MARK: - Private Methods

    private func resolvedDisplayPointSize() -> (width: UInt16, height: UInt16) {
        let sourceSize: CGSize
        if rendererViewSize.width.isFinite, rendererViewSize.height.isFinite,
            rendererViewSize.width >= 1, rendererViewSize.height >= 1
        {
            sourceSize = rendererViewSize
        } else {
            sourceSize = Self.defaultDisplayPointSize
        }

        let minDim = Int(DisplayModeCalculator.minimumPointDimension)
        let widthInt = max(minDim, min(Int(UInt16.max), Int(sourceSize.width.rounded())))
        let heightInt = max(minDim, min(Int(UInt16.max), Int(sourceSize.height.rounded())))

        return (UInt16(widthInt), UInt16(heightInt))
    }

    // MARK: - Methods

    var deviceSupportsHDR: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let screen =
            scenes.first(where: { $0.activationState == .foregroundActive })?.screen
            ?? scenes.first?.screen
        return (screen?.potentialEDRHeadroom ?? 1.0) > 1.0
    }

    func updateRendererViewSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return
        }

        rendererViewSize = size

        guard case .authorized = clientSessionState else { return }

        guard let last = lastRequestedDisplayConfiguration else {
            sendDisplayConfigurationRequest(force: true)
            return
        }

        let resolved = resolvedDisplayPointSize()
        guard resolved.width != last.pointWidth || resolved.height != last.pointHeight else {
            displayConfigurationDebounceTask?.cancel()
            displayConfigurationDebounceTask = nil
            return
        }

        displayConfigurationDebounceTask?.cancel()
        displayConfigurationDebounceTask = Task { @MainActor [weak self] in

            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }

            guard let self, !Task.isCancelled else { return }

            self.displayConfigurationDebounceTask = nil
            self.sendDisplayConfigurationRequest()
        }
    }

    func sendDisplayConfigurationRequest(force: Bool = false) {
        guard trustOperationsAvailable, trustedConnectionState == .connected,
            case .authorized(let connectionID, let grant) = clientSessionState,
            activeAuthenticatedConnectionID == connectionID
        else { return }

        displayConfigurationDebounceTask?.cancel()
        displayConfigurationDebounceTask = nil

        let points = resolvedDisplayPointSize()
        let prefs = currentPeerPreferences

        let supportedCodecs = VideoCodecCapabilities.supportedDecodeCodecs()
        let request = DisplayConfigurationRequest(
            pointWidth: points.width, pointHeight: points.height, scale: prefs.displayScale,
            frameRate: prefs.frameRate, bitrate: prefs.bitrate, supportedCodecs: supportedCodecs,
            source: prefs.displaySource, mirrorDisplayID: prefs.mirrorDisplayID,
            supportsHDR: prefs.hdrEnabled && deviceSupportsHDR,
            dimMirroredDisplay: prefs.dimMirroredDisplay)

        if !force, request == lastRequestedDisplayConfiguration { return }

        do {
            try request.validate()
            let payload = try request.serialize()

            let message = StreamMessage.control(.displayConfigurationRequest, payload: payload)

            try sendSessionMessage(message, connectionID: connectionID, sessionID: grant.sessionID)

            lastRequestedDisplayConfiguration = request

            NearaLog.display.info(
                "Configuration requested: \(points.width, privacy: .public)x\(points.height, privacy: .public)pt scale=\(prefs.displayScale.rawValue, privacy: .public) fps=\(prefs.frameRate.rawValue, privacy: .public) bitrate=\(String(describing: prefs.bitrate), privacy: .public)"
            )
        } catch {
            NearaLog.display.error(
                "Configuration request failed: \(String(describing: error), privacy: .public)")
        }
    }

    func updateCurrentPeerPreferences(_ mutate: (inout DevicePreferences) -> Void) {
        let targetFingerprint = activePeerFingerprint ?? latestTrustedDevice?.fingerprint

        guard let targetFingerprint,
            var device = trustedDeviceDirectory.device(fingerprint: targetFingerprint)
        else { return }

        let oldPreferences = device.preferences
        mutate(&device.preferences)

        let screenChanged =
            appliedDisplayConfiguration?.showsDifferentScreen(than: device.preferences) == true

        guard device.preferences != oldPreferences || screenChanged else { return }

        if device.preferences != oldPreferences {
            do {
                let localFP = try localFingerprint()

                try TrustedDeviceStore.save(device, localRole: .client, localFingerprint: localFP)

                try trustedDeviceDirectory.upsert(device)
            } catch {
                NearaLog.display.error(
                    "Failed to persist device preferences: \(String(describing: error), privacy: .public)"
                )
            }
        }

        guard case .authorized = clientSessionState else { return }

        // The Mac keeps the screen a session started with, so a new one needs a new session.
        if screenChanged {
            reconnect(to: targetFingerprint)
        } else {
            sendDisplayConfigurationRequest()
        }
    }

    private func reconnect(to fingerprint: Data) {
        let name = trustedDeviceDirectory.device(fingerprint: fingerprint)?.card.deviceName ?? "Mac"

        disconnectSession()

        displayConfigReconnectTask?.cancel()
        displayConfigReconnectTask = Task { @MainActor [weak self] in
            // Let the old session finish closing before opening the next.
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }

            guard let self, !Task.isCancelled else { return }

            self.displayConfigReconnectTask = nil
            self.openPairedMac(fingerprint: fingerprint, fallbackName: name)
        }
    }

    func acceptDisplayConfigurationApplied(_ payload: Data) throws {
        guard case .authorized(let connectionID, _) = clientSessionState,
            activeAuthenticatedConnectionID == connectionID
        else { throw SessionAuthorizationError.invalidState }

        let applied = try DisplayConfigurationApplied.deserialize(payload)

        appliedDisplayConfiguration = applied
        sessionStatsCollector?.updateAppliedDisplayConfiguration(applied)

        let codecLabel = applied.codec?.displayName ?? "default"
        NearaLog.display.info(
            "Configuration applied: \(applied.mode.pixelWidth, privacy: .public)x\(applied.mode.pixelHeight, privacy: .public) hiDPI=\(applied.mode.hiDPI, privacy: .public) scale=\(applied.mode.scale.rawValue, privacy: .public) @\(applied.frameRate.rawValue, privacy: .public)fps codec=\(codecLabel, privacy: .public) maxBitRate=\(applied.maximumBitRate / 1000, privacy: .public)kbps"
        )
    }

    func clearDisplayConfigurationState() {
        displayConfigurationDebounceTask?.cancel()
        displayConfigurationDebounceTask = nil
        appliedDisplayConfiguration = nil
        lastRequestedDisplayConfiguration = nil
    }
}
