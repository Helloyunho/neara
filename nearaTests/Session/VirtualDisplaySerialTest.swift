//
//  VirtualDisplaySerialTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct VirtualDisplaySerialTest {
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

            print("[VirtualDisplaySerial] PASS:", description)
        }

        let ipadA = Data([0x1E, 0xB7, 0x42, 0x09] + Array(repeating: 7, count: 28))
        let ipadB = Data([0x9C, 0x01, 0x00, 0xFF] + Array(repeating: 7, count: 28))

        let serialA = VirtualDisplaySerial.forDevice(fingerprint: ipadA)
        try check(
            serialA == VirtualDisplaySerial.forDevice(fingerprint: ipadA),
            "same iPad always gets the same serial"
        )
        try check(
            serialA == 0x9EB7_4209,
            "serial is the fingerprint's first four bytes with the top bit set"
        )
        try check(
            serialA != VirtualDisplaySerial.forDevice(fingerprint: ipadB),
            "two iPads get different serials"
        )
        try check(
            VirtualDisplaySerial.forDevice(fingerprint: Data()) != 0,
            "an empty fingerprint still gives a non-zero serial"
        )

        let first = VirtualDisplaySerial.nextUnassigned()
        let second = VirtualDisplaySerial.nextUnassigned()
        try check(
            first != 0 && second != 0 && first != second,
            "manual displays get fresh non-zero serials"
        )
        try check(
            first < VirtualDisplaySerial.deviceBit && second < VirtualDisplaySerial.deviceBit,
            "manual serials never collide with iPad serials"
        )
    }
}
