//
//  SessionKeyboardDevice.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import CoreHID
import Foundation
import Observation
import os

@MainActor @Observable final class SessionKeyboardDevice {
    // MARK: - Private Properties

    private let delegate = KeyboardDeviceDelegate()
    private let fallbackPoster = CGEventKeyboardPoster()
    private let maximumOutstandingReports = 64

    private var device: HIDVirtualDevice?
    private var usingFallback = false
    private var scope: SessionWorkScope?

    private var preparationTask: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var pendingReports: [Data] = []

    /// Last consumer usage queued for this session;
    /// consumer reports are only sent on change.
    private var lastConsumerUsage: UInt16?
    private var dispatchFailed = false
    private var onFailure: ((SessionContext, String) -> Void)?

    // MARK: - Private Methods

    private func permitsInput(context: SessionContext) -> Bool {
        guard state == .owned, let scope, scope.context == context, scope.isActive, !dispatchFailed,
            device != nil || usingFallback
        else { return false }

        return true
    }

    private func startWorkerIfNeeded() {
        guard worker == nil, let scope, let keyboard = device else { return }

        let context = scope.context
        worker = Task { @MainActor in
            defer { worker = nil }

            while permitsInput(context: context) && !pendingReports.isEmpty {
                let report = pendingReports.removeFirst()

                do {
                    try await keyboard.dispatchInputReport(data: report, timestamp: .now)

                } catch {
                    dispatchFailed = true
                    pendingReports.removeAll()
                    let callback = onFailure
                    let wasCurrent = self.scope?.context == context && scope.isActive

                    beginRelease(context: context)

                    // Never report an old worker failure
                    // against a replacement session.
                    if wasCurrent { callback?(context, String(describing: error)) }

                    return
                }
            }
        }
    }

    // MARK: - Types

    enum State: String {
        case unavailable
        case preparing
        case ready
        case owned
        case cleaningUp
        case failed
    }

    enum DeviceError: Error {
        case unavailable
        case invalidSnapshot
        case inactiveSession
        case queueOverflow
    }

    // MARK: - Properties

    private(set) var state: State = .unavailable

    var context: SessionContext? { scope?.context }

    var canPrepare: Bool {
        state == .unavailable && device == nil && !usingFallback && preparationTask == nil
            && cleanupTask == nil
    }

    var canAcquire: Bool {
        state == .ready && (device != nil || usingFallback) && scope == nil && worker == nil
            && cleanupTask == nil && pendingReports.isEmpty && !dispatchFailed
    }

    var canDestroy: Bool {
        (state == .ready || state == .failed) && scope == nil && preparationTask == nil
            && worker == nil && cleanupTask == nil
    }

    // MARK: - Methods

    func prepare() {
        guard canPrepare else { return }
        state = .preparing
        preparationTask = Task { @MainActor in
            defer { preparationTask = nil }

            if let keyboard = HIDVirtualDevice(
                properties: .init(
                    descriptor: SessionKeyboardReports.descriptor, vendorID: 0x1337,
                    productID: 0x0003, product: "Neara Session Keyboard", manufacturer: "Neara",
                    extraProperties: [:]))
            {
                await keyboard.activate(delegate: delegate)
                do {
                    for report in SessionKeyboardReports.released {
                        try await keyboard.dispatchInputReport(data: report, timestamp: .now)
                    }

                    device = keyboard
                    usingFallback = false
                    dispatchFailed = false
                    state = .ready

                    NearaLog.input.info("Keyboard device ready (CoreHID)")
                    return
                } catch {
                    NearaLog.input.warning(
                        "CoreHID keyboard unavailable (\(String(describing: error), privacy: .public)); falling back to CoreGraphics"
                    )
                }
            } else {
                NearaLog.input.info(
                    "CoreHID keyboard unavailable; using CoreGraphics keyboard fallback")
            }

            device = nil
            usingFallback = true
            dispatchFailed = false
            state = .ready
        }
    }

    func acquire(scope: SessionWorkScope, onFailure: @escaping (SessionContext, String) -> Void)
        throws
    {
        guard canAcquire else { throw DeviceError.unavailable }

        try scope.checkActive()

        self.scope = scope
        self.onFailure = onFailure
        self.lastConsumerUsage = nil

        state = .owned

        NearaLog.input.info(
            "Keyboard ownership acquired: \(scope.context.sessionID.uuidString, privacy: .public)")
    }

    func receive(_ input: KeyboardInput, context: SessionContext) throws {
        guard permitsInput(context: context) else { throw DeviceError.inactiveSession }

        guard let reports = SessionKeyboardReports.build(input) else {
            throw DeviceError.invalidSnapshot
        }

        if usingFallback {
            fallbackPoster.apply(input)
            return
        }

        let consumerChanged = reports.consumerUsage != lastConsumerUsage
        let outstanding = pendingReports.count + (worker == nil ? 0 : 1) + (consumerChanged ? 1 : 0)
        guard outstanding < maximumOutstandingReports else { throw DeviceError.queueOverflow }

        // Release a media key before pressing ordinary
        // keys, press it after them, so chords stay ordered.
        if consumerChanged && reports.consumerUsage == nil {
            pendingReports.append(SessionKeyboardReports.consumer(nil))
        }

        pendingReports.append(reports.keyboard)

        if consumerChanged && reports.consumerUsage != nil {
            pendingReports.append(SessionKeyboardReports.consumer(reports.consumerUsage))
        }

        lastConsumerUsage = reports.consumerUsage

        startWorkerIfNeeded()
    }

    func beginRelease(context: SessionContext) {
        guard scope?.context == context, state == .owned else { return }

        // Close admission synchronously.
        state = .cleaningUp
        pendingReports.removeAll()
        onFailure = nil
        cleanupTask = Task { @MainActor in
            defer { cleanupTask = nil }

            // Do not send release-all concurrently
            // with an already-running report.
            if let worker { await worker.value }

            var releaseSucceeded = false
            if usingFallback {
                fallbackPoster.releaseAll()
                releaseSucceeded = true
            } else if let keyboard = device {
                do {
                    for report in SessionKeyboardReports.released {
                        try await keyboard.dispatchInputReport(data: report, timestamp: .now)
                    }

                    releaseSucceeded = true
                } catch {
                    NearaLog.input.error(
                        "Keyboard final release failed: \(String(describing: error), privacy: .public)"
                    )
                }
            }

            scope = nil
            pendingReports.removeAll()
            lastConsumerUsage = nil

            if releaseSucceeded && !dispatchFailed {
                state = .ready
            } else {
                dispatchFailed = true
                state = .failed
            }

            NearaLog.input.info(
                "Keyboard ownership released: \(context.sessionID.uuidString, privacy: .public) success=\(releaseSucceeded, privacy: .public)"
            )
        }
    }

    func prepareAndWait() async {
        if canPrepare { prepare() }

        if let task = preparationTask { await task.value }
    }

    func releaseAndDestroy(context: SessionContext) async {
        if let task = preparationTask { await task.value }

        if state == .owned, scope?.context == context {
            beginRelease(context: context)
        } else if state == .owned, let activeContext = scope?.context {
            beginRelease(context: activeContext)
        }

        if let task = cleanupTask { await task.value }

        if let worker { await worker.value }

        if canDestroy { destroy() }
    }

    func destroy() {
        guard canDestroy else { return }

        // No session or dispatch worker may own
        // the device at this point.
        device = nil
        usingFallback = false
        fallbackPoster.releaseAll()
        dispatchFailed = false
        pendingReports.removeAll()
        state = .unavailable

        NearaLog.input.info("Keyboard device reference released")
    }
}

enum KeyboardDeviceError: Error { case unsupportedReport }

final class KeyboardDeviceDelegate: HIDVirtualDeviceDelegate {
    func hidVirtualDevice(
        _ device: HIDVirtualDevice, receivedSetReportRequestOfType type: HIDReportType,
        id: HIDReportID?, data: Data
    ) async throws { throw KeyboardDeviceError.unsupportedReport }

    func hidVirtualDevice(
        _ device: HIDVirtualDevice, receivedGetReportRequestOfType type: HIDReportType,
        id: HIDReportID?, maxSize: Int
    ) async throws -> Data { throw KeyboardDeviceError.unsupportedReport }
}
