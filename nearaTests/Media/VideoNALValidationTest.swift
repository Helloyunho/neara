//
//  VideoNALValidationTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct VideoNALValidationTest {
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

            print("[VideoNAL] PASS:", description)
        }

        let idr = Data([
            0, 0, 0, 2,
            0x65, 0xAA,
        ])

        let predictive = Data([
            0, 0, 0, 2,
            0x41, 0xBB,
        ])

        let truncated = Data([
            0, 0, 0, 4,
            0x65, 0xAA,
        ])

        let emptyNAL = Data([
            0, 0, 0, 0,
        ])

        try check(
            parseNALUnits(idr, lengthSize: 4)?
                .contains { $0.type == 5 } == true,
            "IDR recognized"
        )

        try check(
            parseNALUnits(predictive, lengthSize: 4)?
                .contains { $0.type == 5 } == false,
            "Predictive frame is not IDR"
        )

        try check(
            parseNALUnits(
                idr + predictive,
                lengthSize: 4
            )?.count == 2,
            "Multiple NAL units parsed"
        )

        try check(
            parseNALUnits(
                truncated,
                lengthSize: 4
            ) == nil,
            "Truncated NAL rejected"
        )

        try check(
            parseNALUnits(
                emptyNAL,
                lengthSize: 4
            ) == nil,
            "Empty NAL rejected"
        )

        try check(
            parseNALUnits(
                Data(),
                lengthSize: 4
            ) == nil,
            "Empty payload rejected"
        )

        try check(
            parseNALUnits(
                idr,
                lengthSize: 3
            ) == nil,
            "Unsupported length size rejected"
        )

        try check(
            parseNALUnits(
                Data([2, 0x65, 0xAA]),
                lengthSize: 1
            )?.first?.type == 5,
            "One-byte length prefix"
        )

        try check(
            parseNALUnits(
                Data([0, 2, 0x65, 0xAA]),
                lengthSize: 2
            )?.first?.type == 5,
            "Two-byte length prefix"
        )

        // HEVC (H.265) 2-byte NAL headers: type = (byte0 >> 1) & 0x3F
        let hevcIDRWithRADL = Data([0, 0, 0, 3, 0x26, 0x01, 0xAA])
        let hevcIDRNoLP = Data([0, 0, 0, 3, 0x28, 0x01, 0xAA])
        let hevcCRA = Data([0, 0, 0, 3, 0x2A, 0x01, 0xAA])
        let hevcTrailR = Data([0, 0, 0, 3, 0x02, 0x01, 0xBB])

        try check(
            parseNALUnits(hevcIDRWithRADL, lengthSize: 4)?
                .contains { $0.isKeyframe(codec: .hevc) } == true,
            "HEVC IDR_W_RADL recognized as keyframe"
        )

        try check(
            parseNALUnits(hevcIDRNoLP, lengthSize: 4)?
                .contains { $0.isKeyframe(codec: .hevc) } == true,
            "HEVC IDR_N_LP recognized as keyframe"
        )

        try check(
            parseNALUnits(hevcCRA, lengthSize: 4)?
                .contains { $0.isKeyframe(codec: .hevc) } == true,
            "HEVC CRA_NUT recognized as keyframe"
        )

        try check(
            parseNALUnits(hevcTrailR, lengthSize: 4)?
                .contains { $0.isKeyframe(codec: .hevc) } == false,
            "HEVC TRAIL_R is not keyframe"
        )

        print("[VideoNAL] ALL CHECKS PASSED")
    }
}
