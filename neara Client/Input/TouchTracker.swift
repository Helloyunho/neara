//
//  TouchTracker.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import UIKit

@MainActor final class TouchTracker {
    // MARK: - Private Properties

    private let maxContacts = TouchInput.maxContacts

    private var contacts: [ObjectIdentifier: TouchContact] = [:]

    // MARK: - Private Methods

    private func allocateID() -> UInt8? {
        let usedIDs = Set(contacts.values.map(\.id))

        return (0..<maxContacts).map { UInt8($0) }.first { !usedIDs.contains($0) }
    }

    private func emitContacts() {
        let snapshot = contacts.values.sorted { $0.id < $1.id }

        onContactsChanged?(snapshot)
    }

    // MARK: - Properties

    var onContactsChanged: (([TouchContact]) -> Void)?

    // MARK: - Methods

    func began(_ touches: Set<UITouch>, in view: UIView, videoRect: CGRect) {
        for touch in touches {
            let identity = ObjectIdentifier(touch)
            let position = touch.location(in: view)

            guard videoRect.contains(position) else { continue }

            guard contacts[identity] == nil, let id = allocateID() else { continue }

            contacts[identity] = TouchContact(id: id, position: position, isTouching: true)
        }
        emitContacts()
    }

    func moved(_ touches: Set<UITouch>, in view: UIView) {
        for touch in touches {
            let identity = ObjectIdentifier(touch)

            contacts[identity]?.position = touch.location(in: view)
        }
        emitContacts()
    }

    func ended(_ touches: Set<UITouch>, in view: UIView) {
        for touch in touches {
            let identity = ObjectIdentifier(touch)

            contacts[identity]?.position = touch.location(in: view)
            contacts[identity]?.isTouching = false
        }
        emitContacts()
        for touch in touches { contacts.removeValue(forKey: ObjectIdentifier(touch)) }
    }

    func cancelAll() {
        let releases = contacts.values.sorted { $0.id < $1.id }.map { contact in
            TouchContact(id: contact.id, position: contact.position, isTouching: false)
        }

        contacts.removeAll()

        guard !releases.isEmpty else { return }

        onContactsChanged?(releases)
    }

    func reset() { contacts.removeAll() }
}
