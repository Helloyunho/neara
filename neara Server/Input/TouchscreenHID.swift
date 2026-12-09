//
//  TouchscreenHID.swift
//  neara Server
//

import CoreHID
import Foundation
import os

nonisolated enum TouchscreenDescriptor {
    // MARK: - Private Properties

    private static let header: [UInt8] = [
        0x05, 0x0D,  // Usage Page (Digitizers)
        0x09, 0x04,  // Usage (Touch Screen)
        0xA1, 0x01,  // Collection (Application)
        0x85, 0x01,  // Report ID (1)
    ]

    private static let fingerCollection: [UInt8] = [
        0x05, 0x0D,  // Usage Page (Digitizers)
        0x09, 0x22,  // Usage (Finger)
        0xA1, 0x02,  // Collection (Logical)

        // Tip Switch (1 bit) + In Range (1 bit)
        0x09, 0x42, 0x09, 0x32, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x02, 0x81, 0x02,

        // Padding (6 bits)
        0x75, 0x06, 0x95, 0x01, 0x81, 0x03,

        // Contact Identifier (8 bits)
        0x09, 0x51, 0x15, 0x00, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02,

        // X and Y (16 bits each)
        0x05, 0x01,  // Generic Desktop
        0x09, 0x30,  // X
        0x09, 0x31,  // Y
        0x15, 0x00, 0x26, 0xFF, 0x7F,  // Logical Maximum (32767)
        0x75, 0x10, 0x95, 0x02, 0x81, 0x02,

        0xC0,  // End Finger Collection
    ]

    private static let footer: [UInt8] = [
        // Scan Time (16 bits, 100 µs units)
        0x05, 0x0D, 0x09, 0x56, 0x66, 0x01, 0x10, 0x55, 0x0C, 0x15, 0x00, 0x27, 0xFF, 0xFF, 0x00,
        0x00, 0x75, 0x10, 0x95, 0x01, 0x81, 0x02, 0x55, 0x00, 0x65, 0x00,

        // Contact Count
        0x05, 0x0D, 0x09, 0x54, 0x15, 0x00, 0x25, maxContacts, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02,

        // Contact Count Maximum (Feature Report)
        0x85, 0x0A, 0x09, 0x55, 0x15, 0x00, 0x25, maxContacts, 0x75, 0x08, 0x95, 0x01, 0xB1, 0x02,

        0xC0,  // End Application Collection
    ]

    // MARK: - Properties

    static let maxContacts: UInt8 = UInt8(TouchInput.maxContacts)

    static let hidDescriptor = Data(
        header + Array(repeating: fingerCollection, count: Int(maxContacts)).flatMap { $0 } + footer
    )
}

enum TouchscreenError: Error { case unsupportedReport }

final class TouchscreenDelegate: HIDVirtualDeviceDelegate {
    func hidVirtualDevice(
        _ device: HIDVirtualDevice, receivedSetReportRequestOfType type: HIDReportType,
        id: HIDReportID?, data: Data
    ) async throws {
        NearaLog.input.debug(
            "Touchscreen SET report: type=\(String(describing: type), privacy: .public) id=\(String(describing: id), privacy: .public) bytes=\(data.count, privacy: .public)"
        )

        throw TouchscreenError.unsupportedReport
    }

    func hidVirtualDevice(
        _ device: HIDVirtualDevice, receivedGetReportRequestOfType type: HIDReportType,
        id: HIDReportID?, maxSize: Int
    ) async throws -> Data {
        if type == .feature, id?.rawValue ?? 0 == 0x0A {
            return Data([0x0A, TouchscreenDescriptor.maxContacts])
        }

        NearaLog.input.debug(
            "Touchscreen GET report: type=\(String(describing: type), privacy: .public) id=\(String(describing: id), privacy: .public) maxSize=\(maxSize, privacy: .public)"
        )

        throw TouchscreenError.unsupportedReport
    }
}

enum TouchReportBuilder {
    static let maxContacts = TouchInput.maxContacts
    static let reportID: UInt8 = 0x01

    static func build(_ contacts: [NormalizedTouchContact], scanTime: UInt16 = 0) -> Data? {
        guard TouchInput(contacts: contacts).isValid else { return nil }
        var data = Data()

        data.appendLE(UInt8(reportID))
        for contact in contacts {
            data.appendLE(contact.isTouching ? UInt8(0x03) : UInt8(0x00))
            data.appendLE(contact.id)
            data.appendLE(contact.x)
            data.appendLE(contact.y)
        }

        let paddingCount = 6 * (maxContacts - contacts.count)

        data.append(Data(repeating: 0, count: paddingCount))

        data.appendLE(scanTime)
        data.appendLE(UInt8(contacts.count))

        return data
    }
}
