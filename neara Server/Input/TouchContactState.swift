//
//  TouchContactState.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

struct TouchContactState {

    private var active: [UInt8: NormalizedTouchContact] = [:]

    private func released(_ contact: NormalizedTouchContact) -> NormalizedTouchContact {
        NormalizedTouchContact(id: contact.id, x: contact.x, y: contact.y, isTouching: false)
    }

    var activeContacts: [NormalizedTouchContact] { active.values.sorted { $0.id < $1.id } }

    mutating func apply(_ input: TouchInput) -> [NormalizedTouchContact]? {
        guard input.isValid else { return nil }

        let incomingIDs = Set(input.contacts.map(\.id))

        var reportContacts = input.contacts

        // Incoming messages are complete snapshots.
        // Release any previously active contact that
        // is no longer represented.
        for previous in activeContacts {
            guard !incomingIDs.contains(previous.id) else { continue }

            reportContacts.append(released(previous))
        }

        reportContacts.sort { $0.id < $1.id }

        guard TouchInput(contacts: reportContacts).isValid else { return nil }

        active.removeAll()

        for contact in input.contacts where contact.isTouching { active[contact.id] = contact }

        return reportContacts
    }

    mutating func releaseAll() -> [NormalizedTouchContact] {
        let releases = activeContacts.map { released($0) }

        active.removeAll()

        return releases
    }
}
