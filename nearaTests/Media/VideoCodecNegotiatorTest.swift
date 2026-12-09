//
//  VideoCodecNegotiatorTest.swift
//  nearaTests
//
//  Created by Helloyunho on 12/7/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct VideoCodecNegotiatorTest {
    @Test func mutualPreferenceAndStepDown() {
        #expect(
            VideoCodecNegotiator.negotiatedCandidates(
                clientSupported: [.hevc42210, .hevc10Bit, .hevc, .h264],
                serverSupported: [.hevc42210, .hevc10Bit, .hevc, .h264])
                == [.hevc42210, .hevc10Bit, .hevc, .h264])

        #expect(
            VideoCodecNegotiator.negotiatedCandidates(
                clientSupported: [.hevc42210, .hevc10Bit, .hevc, .h264],
                serverSupported: [.hevc, .h264]) == [.hevc, .h264])

        #expect(
            VideoCodecNegotiator.negotiatedCandidates(
                clientSupported: [.hevc, .h264], serverSupported: [.h264]) == [.h264])

        #expect(
            VideoCodecNegotiator.negotiatedCandidates(
                clientSupported: [.h264], serverSupported: [.hevc42210, .hevc, .h264]) == [.h264])

        #expect(
            VideoCodecNegotiator.negotiatedCandidates(
                clientSupported: nil, serverSupported: [.hevc, .h264]) == [.hevc, .h264])

        #expect(
            VideoCodecNegotiator.negotiatedCandidates(
                clientSupported: [.hevc, .hevc, .h264], serverSupported: [.hevc, .h264])
                == [.hevc, .h264])

        #expect(
            VideoCodecNegotiator.selectCodec(
                clientSupported: [.hevc42210], serverSupported: [.h264]) == .h264)
    }

    @Test func displayConfigCodecRoundTripAndValidation() throws {
        let request = DisplayConfigurationRequest(
            pointWidth: 1376, pointHeight: 1032, scale: .retina1x, frameRate: .fps60,
            bitrate: .auto, supportedCodecs: [.hevc, .h264])
        let data = try request.serialize()
        let decoded = try DisplayConfigurationRequest.deserialize(data)
        #expect(decoded == request)
        #expect(decoded.supportedCodecs == [.hevc, .h264])

        let emptyCodecs = DisplayConfigurationRequest(
            pointWidth: 1376, pointHeight: 1032, scale: .retina1x, frameRate: .fps60,
            bitrate: .auto, supportedCodecs: [])
        #expect(throws: SessionAuthorizationError.self) {
            try emptyCodecs.validate()
        }

        let tooManyCodecs = DisplayConfigurationRequest(
            pointWidth: 1376, pointHeight: 1032, scale: .retina1x, frameRate: .fps60,
            bitrate: .auto, supportedCodecs: Array(repeating: .h264, count: 9))
        #expect(throws: SessionAuthorizationError.self) {
            try tooManyCodecs.validate()
        }

        let mode = try DisplayModeCalculator.mode(
            pointWidth: 1376, pointHeight: 1032, scale: .retina1x)
        let applied = DisplayConfigurationApplied(
            mode: mode, frameRate: .fps60, maximumBitRate: 50_000_000, codec: .hevc)
        let appliedData = try applied.serialize()
        let decodedApplied = try DisplayConfigurationApplied.deserialize(appliedData)
        #expect(decodedApplied == applied)
        #expect(decodedApplied.codec == .hevc)
    }
}
