//
//  HostSession+Input.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import CoreGraphics
import CoreHID
import Foundation
import os

// MARK: - Authorized session message handling

extension HostSession {
    // MARK: - Private Methods

    private func activePointerDisplayBundle() throws -> SessionDisplay? {
        if isSwitchingDisplay { return nil }

        if (!isStarted || isStarting) && !isEnded && grant.grantedCapabilities.contains(.touchInput)
            && remoteTouchAdmission == nil && !touchDispatchFailed
        {
            return nil
        }

        guard let admission = remoteTouchAdmission, let bundle = displayBundle,
            admission.permitsInput(context: context, deviceGeneration: bundle.generation),
            !touchDispatchFailed, !isTouchCleanupInProgress
        else { throw SessionAuthorizationError.invalidState }

        return bundle
    }

    private func stylusDisplayBounds(for displayID: CGDirectDisplayID) -> CGRect {
        let now = ContinuousClock.now
        if let cached = cachedStylusDisplayBounds, cached.displayID == displayID,
            cached.updatedAt.duration(to: now) < .seconds(1)
        {
            return inputLetterbox?.canvasBounds(forDisplay: cached.bounds) ?? cached.bounds
        }

        let bounds = CGDisplayBounds(displayID)
        cachedStylusDisplayBounds = (displayID, bounds, now)
        return inputLetterbox?.canvasBounds(forDisplay: bounds) ?? bounds
    }

    // MARK: - Methods

    func handleTouchInput(_ message: StreamMessage) throws {
        guard let bundle = try activePointerDisplayBundle() else { return }
        if bundle.touchDevice != nil {
            guard touchReceiver.receive(message) else {
                throw SessionAuthorizationError.invalidMessage
            }
        } else {
            let bounds = stylusDisplayBounds(for: bundle.displayID)
            guard touchFallbackReceiver.receive(message, displayBounds: bounds) else {
                throw SessionAuthorizationError.invalidMessage
            }
        }
    }

    func handleStylusInput(_ message: StreamMessage) throws {
        guard let bundle = try activePointerDisplayBundle() else { return }
        let bounds = stylusDisplayBounds(for: bundle.displayID)
        guard stylusReceiver.receive(message, displayBounds: bounds) else {
            throw SessionAuthorizationError.invalidMessage
        }
    }

    func handleMouseInput(_ message: StreamMessage) throws {
        guard let bundle = try activePointerDisplayBundle() else { return }
        let bounds = stylusDisplayBounds(for: bundle.displayID)
        guard mouseReceiver.receive(message, displayBounds: bounds) else {
            throw SessionAuthorizationError.invalidMessage
        }
    }

    func handleKeyboardInput(_ payload: Data) throws {
        guard let input = KeyboardInput.deserialize(payload) else {
            throw SessionAuthorizationError.invalidMessage
        }

        if (!isStarted || isStarting || isProvisioningKeyboard) && !isEnded
            && grant.grantedCapabilities.contains(.keyboardInput)
            && (keyboardDevice == nil || keyboardDevice?.state == .preparing)
        {
            return
        }

        guard let keyboardDevice else { throw SessionAuthorizationError.invalidState }

        try keyboardDevice.receive(input, context: context)
    }

    func handleGamepadInput(_ message: StreamMessage) throws {
        guard let input = GamepadInput.deserialize(message.payload) else {
            throw SessionAuthorizationError.invalidMessage
        }

        // Snapshots still in flight after the Mac revoked the permission.
        guard !isEnded, grant.grantedCapabilities.contains(.gamepad) else { return }

        gamepadDevices.receive(input, sequence: message.sequenceNumber)
    }

    func sendGamepadRumble(_ rumble: GamepadRumble) {
        guard !isEnded, scope.isActive, grant.grantedCapabilities.contains(.gamepad),
            let payload = rumble.serialize()
        else { return }

        let message = StreamMessage(
            type: .gamepadRumble, flags: [], sequenceNumber: gamepadRumbleSequence, timestamp: 0,
            payload: payload)

        gamepadRumbleSequence &+= 1

        do {
            let authorized = try SessionMessageGate.wrapOutgoing(
                message, localRole: .host, connectionID: context.connectionID,
                authorizedConnectionID: context.connectionID, grant: grant)

            sendSessionData(authorized.serialize(), context, nil)
        } catch {
            NearaLog.input.error(
                "Gamepad rumble not sent: \(String(describing: error), privacy: .public)")
        }
    }

    func requestKeyframe() { activeVideoSender?.requestRecovery() }

    func handleVideoFeedback(_ feedback: VideoFeedback) {
        activeVideoSender?.receiveFeedback(feedback)
    }

    func handleLatencyProbe(_ message: StreamMessage) {
        guard let probe = LatencyProbe.deserialize(message.payload) else {
            NearaLog.input.warning("Stats: ignoring malformed latency probe")
            return
        }

        guard let hostCaptureMicros = activeCaptureTimebase?.now() else { return }

        guard !isEnded, scope.isActive else { return }

        let reply = LatencyProbeReply(
            clientMicros: probe.clientMicros, hostCaptureMicros: hostCaptureMicros)

        let replyMessage = StreamMessage(
            type: .latencyProbeReply, flags: [], sequenceNumber: latencyProbeReplySequence,
            timestamp: hostCaptureMicros, payload: reply.serialize())

        latencyProbeReplySequence &+= 1

        do {
            let authorized = try SessionMessageGate.wrapOutgoing(
                replyMessage, localRole: .host, connectionID: context.connectionID,
                authorizedConnectionID: context.connectionID, grant: grant)

            sendSessionData(authorized.serialize(), context, nil)
        } catch {
            NearaLog.input.error(
                "Stats: failed to send latency probe reply: \(String(describing: error), privacy: .public)"
            )
        }
    }

    func noteClientActivity() {
        guard !isEnded else { return }

        lastClientMessageAt = ContinuousClock.now

        if inputReleasedByWatchdog {
            inputReleasedByWatchdog = false
            NearaLog.input.info("Watchdog: client activity resumed")
        }

        guard inputWatchdogTask == nil else { return }

        let sessionContext = context

        inputWatchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }

                guard let self, self.inputWatchdogTick(context: sessionContext) else { return }
            }
        }
    }

    /// Returns false when the session the watchdog was
    /// started for is gone, which ends the watchdog.
    func inputWatchdogTick(context: SessionContext) -> Bool {
        guard !isEnded, scope.isActive, self.context == context else {
            inputWatchdogTask = nil
            lastClientMessageAt = nil
            inputReleasedByWatchdog = false
            return false
        }

        guard !inputReleasedByWatchdog, let last = lastClientMessageAt,
            last.duration(to: .now) > inputSilenceLimit
        else { return true }

        inputReleasedByWatchdog = true

        NearaLog.input.warning("Watchdog: no client messages for 2s; releasing remote input")

        touchReceiver.releaseAll()
        let bounds = displayBundle.map { CGDisplayBounds($0.displayID) } ?? .zero
        touchFallbackReceiver.release(displayBounds: bounds)
        stylusReceiver.release(displayBounds: bounds)
        mouseReceiver.release(displayBounds: bounds)

        try? keyboardDevice?.receive(.released, context: context)

        gamepadDevices.releaseInput()

        return true
    }

    func stopInputWatchdog() {
        inputWatchdogTask?.cancel()
        inputWatchdogTask = nil
        lastClientMessageAt = nil
        inputReleasedByWatchdog = false
    }
}

extension HostSession {
    // MARK: - Private Methods

    private func isAdmissionActive(_ admission: SessionTouchAdmission) -> Bool {
        guard remoteTouchAdmission === admission, let currentGeneration = displayBundle?.generation,
            admission.permitsInput(context: admission.context, deviceGeneration: currentGeneration),
            !touchDispatchFailed
        else { return false }
        return true
    }

    // MARK: - Methods

    func performEnableTouch() throws {
        guard !isEnded, scope.isActive, let bundle = displayBundle else {
            throw SessionAuthorizationError.invalidState
        }

        if remoteTouchAdmission != nil {
            activePlan.touch = true
            return
        }

        touchDispatchFailed = false
        let bounds = CGDisplayBounds(bundle.displayID)
        touchReceiver.onReport = nil
        touchReceiver.releaseAll()
        touchFallbackReceiver.onEvents = nil
        touchFallbackReceiver.release(displayBounds: bounds)
        stylusReceiver.onEvents = nil
        stylusReceiver.release(displayBounds: bounds)
        mouseReceiver.onEvents = nil
        mouseReceiver.release(displayBounds: bounds)

        let generation = bundle.generation

        let admission = SessionTouchAdmission(scope: scope, deviceGeneration: generation)

        remoteTouchAdmission = admission

        touchReceiver.onReport = { [weak self, weak admission] report in
            guard let self, let admission, self.isAdmissionActive(admission) else { return }
            self.enqueueTouchReport(report)
        }

        touchFallbackReceiver.onEvents = { [weak self, weak admission] events in
            guard let self, let admission, self.isAdmissionActive(admission) else { return }
            self.mouseEventPoster.post(events)
        }

        stylusReceiver.onEvents = { [weak self, weak admission] events in
            guard let self, let admission, self.isAdmissionActive(admission) else { return }
            self.stylusEventPoster.post(events)
        }

        mouseReceiver.onEvents = { [weak self, weak admission] events in
            guard let self, let admission, self.isAdmissionActive(admission) else { return }
            self.mouseEventPoster.post(events)
        }

        activePlan.touch = true

        if bundle.touchDevice == nil {
            NearaLog.input.info(
                "CoreHID touchscreen unavailable; using CoreGraphics touch fallback")
        }

        NearaLog.input.info(
            "Touch remote ownership acquired: \(self.scope.context.sessionID.uuidString, privacy: .public)"
        )
    }

    func performDisableTouch() async {
        activePlan.touch = false

        if let admission = remoteTouchAdmission { beginRemoteTouchCleanup(admission) }

        if let task = touchCleanupTask { await task.value }
    }

    func beginRemoteTouchCleanup(_ admission: SessionTouchAdmission) {
        admission.close()

        guard remoteTouchAdmission === admission, touchCleanupTask == nil else { return }

        let bounds = displayBundle.map { CGDisplayBounds($0.displayID) } ?? .zero
        touchFallbackReceiver.release(displayBounds: bounds)
        touchFallbackReceiver.onEvents = nil
        stylusReceiver.release(displayBounds: bounds)
        stylusReceiver.onEvents = nil
        mouseReceiver.release(displayBounds: bounds)
        mouseReceiver.onEvents = nil
        touchReceiver.onReport = nil

        pendingTouchReports.removeAll()

        isTouchCleanupInProgress = true

        let generation = admission.deviceGeneration

        touchCleanupTask = Task { @MainActor in
            defer {
                touchCleanupTask = nil
                isTouchCleanupInProgress = false
            }

            if let worker = touchDispatchTask { await worker.value }

            guard remoteTouchAdmission === admission, displayBundle?.generation == generation else {
                return
            }

            let releases = (0..<TouchInput.maxContacts).map {
                NormalizedTouchContact(id: UInt8($0), x: 0, y: 0, isTouching: false)
            }

            var releaseSucceeded = false

            if let device = displayBundle?.touchDevice,
                let report = TouchReportBuilder.build(releases)
            {
                do {
                    try await device.dispatchInputReport(data: report, timestamp: .now)

                    releaseSucceeded = true
                } catch {
                    NearaLog.input.error(
                        "Touch session release failed: \(String(describing: error), privacy: .public)"
                    )
                }
            }

            touchReceiver.releaseAll()
            pendingTouchReports.removeAll()

            remoteTouchAdmission = nil

            if !releaseSucceeded { touchDispatchFailed = true }

            NearaLog.input.info(
                "Touch remote ownership released: \(admission.context.sessionID.uuidString, privacy: .public) success=\(releaseSucceeded, privacy: .public)"
            )
        }
    }

    func permitsTouchDispatch(admission: SessionTouchAdmission, generation: UUID) -> Bool {
        guard displayBundle?.generation == generation, !touchDispatchFailed,
            !isTouchCleanupInProgress
        else { return false }

        return remoteTouchAdmission === admission
            && admission.permitsInput(context: admission.context, deviceGeneration: generation)
    }

    func enqueueTouchReport(_ report: Data) {
        guard let device = displayBundle?.touchDevice, let generation = displayBundle?.generation,
            let admission = remoteTouchAdmission
        else { return }

        guard permitsTouchDispatch(admission: admission, generation: generation) else { return }

        if pendingTouchReports.count >= maximumPendingTouchReports {
            pendingTouchReports.removeFirst()
            NearaLog.input.debug("Digitizer queue full; dropped oldest report")
        }

        pendingTouchReports.append(report)

        guard touchDispatchTask == nil else { return }

        touchDispatchTask = Task { @MainActor in
            defer { touchDispatchTask = nil }

            while permitsTouchDispatch(admission: admission, generation: generation),
                !pendingTouchReports.isEmpty
            {
                let next = pendingTouchReports.removeFirst()

                do { try await device.dispatchInputReport(data: next, timestamp: .now) } catch {
                    handleTouchDispatchFailure(reason: String(describing: error))

                    break
                }
            }
        }
    }

    func handleTouchDispatchFailure(reason: String) {
        NearaLog.input.error("Touch dispatch failed: \(reason, privacy: .public)")

        touchDispatchFailed = true

        pendingTouchReports.removeAll()

        if let admission = remoteTouchAdmission {
            admission.close()

            beginRemoteTouchCleanup(admission)

            onFatalError("Touch dispatch failed: \(reason)")
        }
    }
}
