//
//  TouchInput.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import Foundation

struct TouchContact {
    let id: UInt8
    var position: CGPoint
    var isTouching: Bool
}

nonisolated struct NormalizedTouchContact: Equatable {
    let id: UInt8
    let x: UInt16
    let y: UInt16
    let isTouching: Bool
}

nonisolated struct TouchInput: Equatable {
    // MARK: - Properties

    nonisolated static let maxContacts = 5
    nonisolated static let maximumPayloadSize = 1 + maxContacts * 6
    nonisolated static let maxCoordinate: UInt16 = 32767

    let contacts: [NormalizedTouchContact]

    var isValid: Bool {
        guard contacts.count <= Self.maxContacts else { return false }

        var seenIDs = Set<UInt8>()

        for contact in contacts {
            guard contact.id < Self.maxContacts,

                contact.x <= Self.maxCoordinate, contact.y <= Self.maxCoordinate,

                seenIDs.insert(contact.id).inserted
            else { return false }
        }

        return true
    }

    // MARK: - Methods

    static func deserialize(_ data: Data) -> Self? {
        var reader = BinaryReader(data: data)
        guard let count = reader.readBE(UInt8.self),
            count <= UInt8(Self.maxContacts),
            data.count == 1 + Int(count) * 6
        else { return nil }

        var contacts: [NormalizedTouchContact] = []

        for _ in 0..<count {
            guard let id = reader.readBE(UInt8.self),
                let flags = reader.readBE(UInt8.self),
                let x = reader.readBE(UInt16.self),
                let y = reader.readBE(UInt16.self),
                flags & 0xFE == 0
            else { return nil }

            contacts.append(NormalizedTouchContact(id: id, x: x, y: y, isTouching: flags & 1 != 0))
        }

        let input = Self(contacts: contacts)

        return input.isValid ? input : nil
    }

    func serialize() -> Data? {
        guard isValid else { return nil }

        var data = Data()

        data.appendBE(UInt8(contacts.count))
        for contact in contacts {
            data.appendBE(contact.id)
            data.appendBE(contact.isTouching ? UInt8(1) : UInt8(0))
            data.appendBE(contact.x)
            data.appendBE(contact.y)
        }

        return data
    }
}
