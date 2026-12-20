//
//  TouchReceiver.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

@MainActor final class TouchReceiver {

    private var state = TouchContactState()
    private var suppressedIDs: Set<UInt8> = []

    var hasActiveContacts: Bool { !state.activeContacts.isEmpty }
    var onReport: ((Data) -> Void)?

    /// Set when the picture has bars, so touches on it land on the right spot of the screen.
    var letterbox: CanvasLetterbox?
    /// Clockwise rotation of the target display, used to invert macOS's HID touch rotation.
    var displayRotation: DisplayRotation = .degrees0

    @discardableResult func receive(_ data: Data) -> Bool {
        guard let message = StreamMessage.deserialize(data) else { return false }

        return receive(message)
    }

    @discardableResult func receive(_ message: StreamMessage) -> Bool {
        let scanTime = UInt16(truncatingIfNeeded: message.timestamp / 100)
        guard message.type == .touchInput,

            let input = TouchInput.deserialize(message.payload),

            let reportHandler = onReport
        else { return false }

        // Clear any suppressed finger IDs once those fingers have actually lifted.
        if !suppressedIDs.isEmpty {
            let stillTouching = Set(input.contacts.filter(\.isTouching).map(\.id))
            suppressedIDs.formIntersection(stillTouching)
        }

        let filteredContacts = input.contacts.filter { !suppressedIDs.contains($0.id) }.map {
            var point = letterbox?.displayCoordinate(x: $0.x, y: $0.y) ?? (x: $0.x, y: $0.y)
            if displayRotation != .degrees0 {
                point = displayRotation.panelCoordinate(x: point.x, y: point.y)
            }

            return NormalizedTouchContact(
                id: $0.id, x: point.x, y: point.y, isTouching: $0.isTouching)
        }
        let previousActiveCount = state.activeContacts.count
        let nextTouching = filteredContacts.filter(\.isTouching)

        let effectiveInput: TouchInput
        if previousActiveCount >= 3 && !nextTouching.isEmpty
            && nextTouching.count < previousActiveCount
        {
            // Workaround for macOS WindowServer bug (observed on macOS 27.3 beta):
            // generic USB HID Touch Screen staggered lifts (3 -> 2 -> 1 -> 0) during
            // slow 3-finger Spaces swipes can strand the transition mid-way.
            // Releasing all 3+ contacts atomically avoids it; re-evaluate on 27.3 GA.
            suppressedIDs.formUnion(nextTouching.map(\.id))
            effectiveInput = TouchInput(contacts: [])
        } else {
            effectiveInput = TouchInput(contacts: filteredContacts)
        }

        guard let contacts = state.apply(effectiveInput) else { return false }
        if contacts.isEmpty && previousActiveCount == 0 { return true }

        guard let report = TouchReportBuilder.build(contacts, scanTime: scanTime) else {
            return false
        }

        reportHandler(report)

        // When all contacts have lifted, emit a trailing ContactCount=0 idle
        // report so macOS multi-touch gesture recognizers cleanly commit.
        if state.activeContacts.isEmpty, !contacts.isEmpty,
            let idleReport = TouchReportBuilder.build([], scanTime: scanTime &+ 1)
        {
            reportHandler(idleReport)
        }

        return true
    }

    func releaseAll() {
        suppressedIDs.removeAll()
        let contacts = state.releaseAll()

        guard !contacts.isEmpty,

            let report = TouchReportBuilder.build(contacts)
        else { return }

        onReport?(report)
        if let idleReport = TouchReportBuilder.build([]) { onReport?(idleReport) }
    }
}
