//
//  TouchContactStateTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct TouchContactStateTest {
    enum TestError: Error {
        case failed(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        func check(
            _ condition: Bool,
            _ description: String
        ) throws {
            guard condition else {
                throw TestError.failed(description)
            }

            print("[TouchState] PASS:", description)
        }

        let first = NormalizedTouchContact(
            id: 0,
            x: 16384,
            y: 8192,
            isTouching: true
        )

        let second = NormalizedTouchContact(
            id: 1,
            x: 32767,
            y: 32767,
            isTouching: true
        )

        let firstRelease = NormalizedTouchContact(
            id: 0,
            x: first.x,
            y: first.y,
            isTouching: false
        )

        let secondRelease = NormalizedTouchContact(
            id: 1,
            x: second.x,
            y: second.y,
            isTouching: false
        )

        let valid = TouchInput(
            contacts: [first, second]
        )

        try check(
            valid.isValid,
            "Two unique contacts accepted"
        )

        guard let data = valid.serialize()
        else {
            throw TestError.failed("Serialization")
        }

        try check(
            TouchInput.deserialize(data) == valid,
            "Touch wire roundtrip"
        )

        let duplicate = TouchInput(
            contacts: [first, first]
        )

        try check(
            duplicate.serialize() == nil,
            "Duplicate contact serialization rejected"
        )

        var duplicatePayload = data

        // Second contact ID begins at byte 7.
        duplicatePayload[7] = 0

        try check(
            TouchInput.deserialize(
                duplicatePayload
            ) == nil,
            "Duplicate wire contact rejected"
        )

        try check(
            TouchReportBuilder.build(
                duplicate.contacts
            ) == nil,
            "Duplicate HID contact rejected"
        )

        let third = NormalizedTouchContact(
            id: 2,
            x: 8192,
            y: 16384,
            isTouching: true
        )

        let fourth = NormalizedTouchContact(
            id: 3,
            x: 24576,
            y: 24576,
            isTouching: true
        )

        let fourContacts = TouchInput(
            contacts: [first, second, third, fourth]
        )

        try check(
            fourContacts.isValid,
            "Four unique contacts accepted"
        )

        guard let fourData = fourContacts.serialize()
        else {
            throw TestError.failed("Four-contact serialization")
        }

        try check(
            TouchInput.deserialize(fourData) == fourContacts,
            "Four-contact wire roundtrip"
        )

        guard
            let fourReport = TouchReportBuilder.build(
                fourContacts.contacts
            )
        else {
            throw TestError.failed("Four-contact HID report")
        }

        try check(
            fourReport.count == 34 && fourReport[33] == 4,
            "Four-contact HID report length and count"
        )

        let invalidID = NormalizedTouchContact(
            id: UInt8(TouchInput.maxContacts),
            x: 0,
            y: 0,
            isTouching: true
        )

        try check(
            !TouchInput(
                contacts: [invalidID]
            ).isValid,
            "Unsupported contact ID rejected"
        )

        let invalidCoordinate =
            NormalizedTouchContact(
                id: 0,
                x: 32768,
                y: 0,
                isTouching: true
            )

        try check(
            TouchReportBuilder.build(
                [invalidCoordinate]
            ) == nil,
            "Invalid HID coordinate rejected"
        )

        var state = TouchContactState()

        try check(
            state.apply(valid) == [first, second],
            "Two contacts pressed"
        )

        try check(
            state.activeContacts.count == 2,
            "Two active contacts retained"
        )

        try check(
            state.apply(duplicate) == nil,
            "Invalid snapshot rejected"
        )

        try check(
            state.activeContacts == [first, second],
            "Invalid input preserves valid state"
        )

        try check(
            state.apply(
                TouchInput(contacts: [second])
            ) == [firstRelease, second],
            "Missing contact explicitly released"
        )

        try check(
            state.activeContacts == [second],
            "Only remaining contact retained"
        )

        try check(
            state.releaseAll() == [secondRelease],
            "Disconnect releases remaining contact"
        )

        try check(
            state.activeContacts.isEmpty,
            "Disconnect clears contact state"
        )

        try check(
            state.releaseAll().isEmpty,
            "Repeated release harmless"
        )

        _ = state.apply(valid)

        try check(
            state.apply(
                TouchInput(contacts: [])
            ) == [firstRelease, secondRelease],
            "Empty snapshot releases both contacts"
        )

        guard
            let report = TouchReportBuilder.build(
                [firstRelease, secondRelease]
            )
        else {
            throw TestError.failed("Release report")
        }

        try check(
            report.count == 34,
            "HID report has expected length"
        )

        try check(
            report[0] == 1,
            "Correct HID report ID"
        )

        try check(
            report[1] == 0 && report[7] == 0,
            "Both tip switches cleared"
        )

        try check(
            report[2] == 0 && report[8] == 1,
            "Original contact IDs preserved"
        )

        try check(
            report[33] == 2,
            "Two explicit release records"
        )

        print("[TouchState] ALL CHECKS PASSED")
    }
}
