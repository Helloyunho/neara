//
//  StylusEventPoster.swift
//  neara Server
//
//  Created by Helloyunho on 12/6/26.
//

import CoreGraphics
import Foundation
import os

nonisolated enum StylusPointKind: Equatable, Sendable {
    case move
    case down
    case drag
    case up
    case rightDown
    case rightDrag
    case rightUp
}

nonisolated enum StylusEvent: Equatable, Sendable {
    case proximity(entering: Bool, isEraser: Bool, location: CGPoint)
    case point(
        kind: StylusPointKind, location: CGPoint, rawX: UInt16, rawY: UInt16, pressure: Double,
        tiltX: Double, tiltY: Double, rotation: Double, buttons: Int64, clickCount: Int64)
}

@MainActor final class StylusEventPoster {
    // MARK: - Private Properties

    private static let vendorID: Int64 = 0x1337
    private static let tabletID: Int64 = 1
    private static let capabilityMask: Int64 = 0x0FFF
    private static let penPointerType: Int64 = 1
    private static let eraserPointerType: Int64 = 3
    private static let tabletPointSubtype: Int64 = 1

    private let eventSource = CGEventSource(stateID: .hidSystemState)

    private var activeDeviceID: Int64 = StylusEventPoster.penDeviceID
    private var hasPostAccess = false
    private var hasRequestedAccess = false

    // MARK: - Properties

    static let penDeviceID: Int64 = 1
    static let eraserDeviceID: Int64 = 2

    // MARK: - Methods

    func ensurePostAccessIfNeeded() {
        if hasPostAccess { return }
        if CGPreflightPostEventAccess() {
            hasPostAccess = true
            return
        }
        guard !hasRequestedAccess else { return }

        hasRequestedAccess = true
        CGRequestPostEventAccess()
        NearaLog.input.warning("Accessibility permission required for Apple Pencil stylus input")
    }

    func post(_ events: [StylusEvent]) {
        if !hasPostAccess {
            guard CGPreflightPostEventAccess() else {
                ensurePostAccessIfNeeded()
                return
            }
            hasPostAccess = true
        }

        for item in events {
            switch item {
            case .proximity(let entering, let isEraser, let location):
                guard let event = CGEvent(source: eventSource) else { continue }

                let deviceID = isEraser ? Self.eraserDeviceID : Self.penDeviceID
                let pointerType = isEraser ? Self.eraserPointerType : Self.penPointerType
                if entering { activeDeviceID = deviceID }

                event.type = .tabletProximity
                event.location = location
                event.setIntegerValueField(.tabletProximityEventVendorID, value: Self.vendorID)
                event.setIntegerValueField(.tabletProximityEventTabletID, value: Self.tabletID)
                event.setIntegerValueField(.tabletProximityEventPointerID, value: deviceID)
                event.setIntegerValueField(.tabletProximityEventDeviceID, value: deviceID)
                event.setIntegerValueField(
                    .tabletProximityEventSystemTabletID, value: Self.tabletID)
                event.setIntegerValueField(
                    .tabletProximityEventVendorPointerType, value: pointerType)
                event.setIntegerValueField(
                    .tabletProximityEventVendorPointerSerialNumber, value: deviceID)
                event.setIntegerValueField(.tabletProximityEventVendorUniqueID, value: deviceID)
                event.setIntegerValueField(
                    .tabletProximityEventCapabilityMask, value: Self.capabilityMask)
                event.setIntegerValueField(.tabletProximityEventPointerType, value: pointerType)
                event.setIntegerValueField(
                    .tabletProximityEventEnterProximity, value: entering ? 1 : 0)
                event.post(tap: .cghidEventTap)

            case .point(
                let kind, let location, let rawX, let rawY, let pressure, let tiltX, let tiltY,
                let rotation, let buttons, let clickCount):
                let cgType: CGEventType
                let mouseButton: CGMouseButton
                switch kind {
                case .move:
                    cgType = .mouseMoved
                    mouseButton = .left
                case .down:
                    cgType = .leftMouseDown
                    mouseButton = .left
                case .drag:
                    cgType = .leftMouseDragged
                    mouseButton = .left
                case .up:
                    cgType = .leftMouseUp
                    mouseButton = .left
                case .rightDown:
                    cgType = .rightMouseDown
                    mouseButton = .right
                case .rightDrag:
                    cgType = .rightMouseDragged
                    mouseButton = .right
                case .rightUp:
                    cgType = .rightMouseUp
                    mouseButton = .right
                }

                guard
                    let event = CGEvent(
                        mouseEventSource: eventSource, mouseType: cgType,
                        mouseCursorPosition: location, mouseButton: mouseButton)
                else { continue }

                event.setIntegerValueField(.mouseEventSubtype, value: Self.tabletPointSubtype)
                if kind != .move {
                    event.setIntegerValueField(.mouseEventClickState, value: clickCount)
                }
                event.setIntegerValueField(.tabletEventDeviceID, value: activeDeviceID)
                event.setIntegerValueField(.tabletEventPointX, value: Int64(rawX))
                event.setIntegerValueField(.tabletEventPointY, value: Int64(rawY))
                event.setIntegerValueField(.tabletEventPointZ, value: 0)
                event.setIntegerValueField(.tabletEventPointButtons, value: buttons)
                event.setDoubleValueField(.tabletEventPointPressure, value: pressure)
                event.setDoubleValueField(.tabletEventTiltX, value: tiltX)
                event.setDoubleValueField(.tabletEventTiltY, value: tiltY)
                event.setDoubleValueField(.tabletEventRotation, value: rotation)
                event.post(tap: .cghidEventTap)
            }
        }
    }
}
