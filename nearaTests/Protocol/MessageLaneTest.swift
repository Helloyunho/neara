//
//  MessageLaneTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct MessageLaneTest {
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

            print("[MessageLane] PASS:", description)
        }

        let expected: [(MessageType, MessageLane)] = [
            (.videoConfiguration, .video),
            (.videoFrame, .video),
            (.touchInput, .input),
            (.stylusInput, .input),
            (.mouseInput, .input),
            (.requestKeyframe, .control),
            (.keyboardInput, .input),
            (.gamepadInput, .input),
            (.audioConfiguration, .control),
            (.audioFrame, .audio),
            (.microphoneConfiguration, .control),
            (.microphoneFrame, .microphone),
            (.latencyProbe, .control),
            (.latencyProbeReply, .control),
            (.diagnostic, .control),
            (.pairingFinalize, .control),
            (.pairingFinalizeAck, .control),
            (.reconnectRequest, .control),
            (.reconnectAck, .control),
            (.sessionRequest, .control),
            (.sessionGrant, .control),
            (.sessionDenied, .control),
            (.sessionEnd, .control),
            (.sessionEndAck, .control),
            (.sessionGrantAck, .control),
            (.sessionReady, .control),
            (.permissionChangeRequest, .control),
            (.permissionChangeResult, .control),
            (.displayConfigurationRequest, .control),
            (.displayConfigurationApplied, .control),
        ]

        for (type, lane) in expected {
            try check(
                MessageLane(type) == lane,
                "\(type) travels on \(lane)"
            )
        }

        func serialized(_ type: MessageType) -> Data {
            StreamMessage(
                type: type,
                flags: [],
                sequenceNumber: 1,
                timestamp: 0,
                payload: Data([1, 2, 3])
            ).serialize()
        }

        try check(
            MessageLane.of(serialized: serialized(.touchInput)) == .input,
            "serialized touch reads as input"
        )
        try check(
            MessageLane.of(serialized: serialized(.videoFrame)) == .video,
            "serialized video frame reads as video"
        )
        try check(
            MessageLane.of(serialized: serialized(.audioFrame)) == .audio,
            "serialized audio frame reads as audio"
        )
        try check(
            MessageLane.of(serialized: serialized(.sessionRequest)) == .control,
            "serialized session request reads as control"
        )
        try check(
            MessageLane.of(serialized: Data(count: 10)) == nil,
            "a short buffer has no lane"
        )

        try check(StreamMessage.protocolVersion == 7, "protocol version is 7")
        try check(
            NearaServiceTXT.serviceType == "_neara._udp",
            "Bonjour service is _neara._udp"
        )
    }
}
