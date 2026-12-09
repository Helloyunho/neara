//
//  MouseEventPoster.swift
//  neara Server
//
//  Created by Helloyunho on 12/6/26.
//

import CoreGraphics
import Foundation
import os

nonisolated enum MouseEventKind: Equatable, Sendable {
    case move
    case leftDown
    case leftDrag
    case leftUp
    case rightDown
    case rightDrag
    case rightUp
    case middleDown
    case middleDrag
    case middleUp
}

nonisolated enum MouseEvent: Equatable, Sendable {
    case pointer(kind: MouseEventKind, location: CGPoint, clickCount: Int64)
    case scroll(location: CGPoint, deltaX: Int32, deltaY: Int32, isContinuous: Bool)
}

@MainActor final class MouseEventPoster {
    // MARK: - Private Properties

    private let eventSource = CGEventSource(stateID: .hidSystemState)

    private var hasPostAccess = false
    private var hasRequestedAccess = false
    private var lastPointerLocation: CGPoint?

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
        NearaLog.input.warning("Accessibility permission required for remote mouse input")
    }

    func post(_ events: [MouseEvent]) {
        if !hasPostAccess {
            guard CGPreflightPostEventAccess() else {
                ensurePostAccessIfNeeded()
                return
            }
            hasPostAccess = true
        }

        for item in events {
            switch item {
            case .pointer(let kind, let location, let clickCount):
                let cgType: CGEventType
                let mouseButton: CGMouseButton
                switch kind {
                case .move:
                    cgType = .mouseMoved
                    mouseButton = .left
                case .leftDown:
                    cgType = .leftMouseDown
                    mouseButton = .left
                case .leftDrag:
                    cgType = .leftMouseDragged
                    mouseButton = .left
                case .leftUp:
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
                case .middleDown:
                    cgType = .otherMouseDown
                    mouseButton = .center
                case .middleDrag:
                    cgType = .otherMouseDragged
                    mouseButton = .center
                case .middleUp:
                    cgType = .otherMouseUp
                    mouseButton = .center
                }

                guard
                    let event = CGEvent(
                        mouseEventSource: eventSource, mouseType: cgType,
                        mouseCursorPosition: location, mouseButton: mouseButton)
                else { continue }

                if let previous = lastPointerLocation {
                    let deltaX = Int64((location.x - previous.x).rounded())
                    let deltaY = Int64((location.y - previous.y).rounded())
                    event.setIntegerValueField(.mouseEventDeltaX, value: deltaX)
                    event.setIntegerValueField(.mouseEventDeltaY, value: deltaY)
                }
                lastPointerLocation = location

                if kind != .move {
                    event.setIntegerValueField(.mouseEventClickState, value: clickCount)
                }
                event.post(tap: .cghidEventTap)

            case .scroll(let location, let deltaX, let deltaY, let isContinuous):
                guard
                    let event = CGEvent(
                        scrollWheelEvent2Source: eventSource, units: isContinuous ? .pixel : .pixel,
                        wheelCount: 2, wheel1: deltaY, wheel2: deltaX, wheel3: 0)
                else { continue }

                event.location = location
                event.setIntegerValueField(
                    .scrollWheelEventIsContinuous, value: isContinuous ? 1 : 0)
                event.post(tap: .cghidEventTap)
            }
        }
    }
}
