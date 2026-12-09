//
//  SessionControlMessagesTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct SessionControlMessagesTest {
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

            print("[SessionControlMessages] PASS:", description)
        }

        // MARK: - Protocol version and advertised features

        try check(
            StreamMessage.protocolVersion == 7,
            "StreamMessage.protocolVersion is 7"
        )

        try check(
            NearaBuildInfo.supportedFeatures.contains("permissionChange")
                && NearaBuildInfo.supportedFeatures.contains("displayConfig"),
            "NearaBuildInfo advertises permissionChange and displayConfig"
        )

        // MARK: - Round-trip each control payload

        let permReq = PermissionChangeRequest(
            requestID: UUID(),
            requested: [.videoStreaming, .audioStreaming]
        )
        let permReqDecoded = try PermissionChangeRequest.deserialize(
            try permReq.serialize()
        )
        try check(
            permReqDecoded == permReq,
            "PermissionChangeRequest round-trips"
        )

        for outcome in [
            PermissionChangeOutcome.applied,
            .approved,
            .denied,
            .timedOut,
        ] {
            let permRes = PermissionChangeResult(
                requestID: permReq.requestID,
                outcome: outcome,
                active: [.videoStreaming, .audioStreaming],
                savedGrant: .all
            )
            let decoded = try PermissionChangeResult.deserialize(
                try permRes.serialize()
            )
            try check(
                decoded == permRes,
                "PermissionChangeResult(\(outcome.rawValue)) round-trips"
            )
        }

        let displayReqAuto = DisplayConfigurationRequest(
            pointWidth: 1376,
            pointHeight: 988,
            scale: .retina1x,
            frameRate: .fps60,
            bitrate: .auto
        )
        try check(
            try DisplayConfigurationRequest.deserialize(
                try displayReqAuto.serialize()
            ) == displayReqAuto,
            "DisplayConfigurationRequest(auto) round-trips"
        )

        let displayReqFixed = DisplayConfigurationRequest(
            pointWidth: 988,
            pointHeight: 1376,
            scale: .moreSpace,
            frameRate: .fps120,
            bitrate: .fixed(megabitsPerSecond: 35)
        )
        try check(
            try DisplayConfigurationRequest.deserialize(
                try displayReqFixed.serialize()
            ) == displayReqFixed,
            "DisplayConfigurationRequest(fixed) round-trips"
        )

        let displayApplied = DisplayConfigurationApplied(
            mode: DisplayMode(
                pixelWidth: 2752,
                pixelHeight: 1976,
                hiDPI: true,
                scale: .retina1x
            ),
            frameRate: .fps60,
            maximumBitRate: 50_000_000
        )
        try check(
            try DisplayConfigurationApplied.deserialize(
                try displayApplied.serialize()
            ) == displayApplied,
            "DisplayConfigurationApplied round-trips"
        )

        // MARK: - Oversize (>1024) rejected

        let oversized = Data(repeating: 0x41, count: 1025)

        do {
            _ = try PermissionChangeRequest.deserialize(oversized)
            throw TestError.failed("Oversized PermissionChangeRequest should throw")
        } catch SessionAuthorizationError.invalidMessage {
            try check(true, "Oversized PermissionChangeRequest (>1024) rejected")
        }

        do {
            _ = try PermissionChangeResult.deserialize(oversized)
            throw TestError.failed("Oversized PermissionChangeResult should throw")
        } catch SessionAuthorizationError.invalidMessage {
            try check(true, "Oversized PermissionChangeResult (>1024) rejected")
        }

        do {
            _ = try DisplayConfigurationRequest.deserialize(oversized)
            throw TestError.failed("Oversized DisplayConfigurationRequest should throw")
        } catch SessionAuthorizationError.invalidMessage {
            try check(true, "Oversized DisplayConfigurationRequest (>1024) rejected")
        }

        do {
            _ = try DisplayConfigurationApplied.deserialize(oversized)
            throw TestError.failed("Oversized DisplayConfigurationApplied should throw")
        } catch SessionAuthorizationError.invalidMessage {
            try check(true, "Oversized DisplayConfigurationApplied (>1024) rejected")
        }

        // MARK: - Wrong version rejected

        do {
            let bad = PermissionChangeRequest(
                version: 2,
                requestID: UUID(),
                requested: .all
            )
            _ = try PermissionChangeRequest.deserialize(try bad.serialize())
            throw TestError.failed("Wrong-version PermissionChangeRequest should throw")
        } catch SessionAuthorizationError.unsupportedVersion {
            try check(true, "Wrong-version PermissionChangeRequest rejected")
        }

        do {
            let bad = PermissionChangeResult(
                version: 2,
                requestID: UUID(),
                outcome: .applied,
                active: [.videoStreaming],
                savedGrant: .all
            )
            _ = try PermissionChangeResult.deserialize(try bad.serialize())
            throw TestError.failed("Wrong-version PermissionChangeResult should throw")
        } catch SessionAuthorizationError.unsupportedVersion {
            try check(true, "Wrong-version PermissionChangeResult rejected")
        }

        do {
            let bad = DisplayConfigurationRequest(
                version: 2,
                pointWidth: 1376,
                pointHeight: 988,
                scale: .retina1x,
                frameRate: .fps60,
                bitrate: .auto
            )
            _ = try DisplayConfigurationRequest.deserialize(try bad.serialize())
            throw TestError.failed("Wrong-version DisplayConfigurationRequest should throw")
        } catch SessionAuthorizationError.unsupportedVersion {
            try check(true, "Wrong-version DisplayConfigurationRequest rejected")
        }

        do {
            let bad = DisplayConfigurationApplied(
                version: 2,
                mode: DisplayMode(
                    pixelWidth: 2752,
                    pixelHeight: 1976,
                    hiDPI: true,
                    scale: .retina1x
                ),
                frameRate: .fps60,
                maximumBitRate: 50_000_000
            )
            _ = try DisplayConfigurationApplied.deserialize(try bad.serialize())
            throw TestError.failed("Wrong-version DisplayConfigurationApplied should throw")
        } catch SessionAuthorizationError.unsupportedVersion {
            try check(true, "Wrong-version DisplayConfigurationApplied rejected")
        }

        // MARK: - SessionMessagePolicy raw values and directions

        try check(
            MessageType.permissionChangeRequest.rawValue == 0x27
                && MessageType.permissionChangeResult.rawValue == 0x28
                && MessageType.displayConfigurationRequest.rawValue == 0x29
                && MessageType.displayConfigurationApplied.rawValue == 0x2A,
            "MessageType raw values match 0x27...0x2A"
        )

        let expectedPolicies: [(MessageType, DeviceRole)] = [
            (.permissionChangeRequest, .client),
            (.permissionChangeResult, .host),
            (.displayConfigurationRequest, .client),
            (.displayConfigurationApplied, .host),
        ]

        for (type, expectedSender) in expectedPolicies {
            guard let policy = SessionMessagePolicy.policy(for: type) else {
                throw TestError.failed("Missing policy for \(type)")
            }

            try check(
                policy.senderRole == expectedSender
                    && policy.requiredCapability == .videoStreaming
                    && !policy.allowsEmptyPayload && policy.maximumPayloadSize == 1024,
                "Policy for \(type) has sender \(expectedSender), videoStreaming, max 1024"
            )
        }

        // MARK: - SessionDenial backward compatibility & busy reason

        let denialRequestID = UUID()
        let denialPairingID = UUID()

        let legacyDenialObject: [String: Any] = [
            "version": 1,
            "requestID": denialRequestID.uuidString,
            "pairingRequestID": denialPairingID.uuidString,
            "reason": "declined",
        ]
        let legacyDenialJSON = try JSONSerialization.data(
            withJSONObject: legacyDenialObject
        )
        let decodedLegacyDenial = try SessionDenial.deserialize(
            legacyDenialJSON
        )
        try check(
            decodedLegacyDenial.version == 1 && decodedLegacyDenial.requestID == denialRequestID
                && decodedLegacyDenial.pairingRequestID == denialPairingID
                && decodedLegacyDenial.reason == .declined
                && decodedLegacyDenial.busyDeviceName == nil,
            "SessionDenial JSON without busyDeviceName still decodes"
        )

        let busyDenial = SessionDenial(
            version: 1,
            requestID: denialRequestID,
            pairingRequestID: denialPairingID,
            reason: .busy,
            busyDeviceName: "My iPad"
        )
        let decodedBusyDenial = try SessionDenial.deserialize(
            try busyDenial.serialize()
        )
        try check(
            decodedBusyDenial == busyDenial,
            "SessionDenial with .busy and busyDeviceName round-trips"
        )

        let screenRecordingDenial = SessionDenial(
            version: 1,
            requestID: denialRequestID,
            pairingRequestID: denialPairingID,
            reason: .screenRecordingMissing
        )
        let decodedScreenRecordingDenial = try SessionDenial.deserialize(
            try screenRecordingDenial.serialize()
        )
        try check(
            decodedScreenRecordingDenial == screenRecordingDenial,
            "SessionDenial with .screenRecordingMissing round-trips"
        )

        let unknownReasonDenialObject: [String: Any] = [
            "version": 1,
            "requestID": denialRequestID.uuidString,
            "pairingRequestID": denialPairingID.uuidString,
            "reason": "futureUnknownReason",
        ]
        let unknownReasonDenialJSON = try JSONSerialization.data(
            withJSONObject: unknownReasonDenialObject
        )
        let decodedUnknownReasonDenial = try SessionDenial.deserialize(
            unknownReasonDenialJSON
        )
        try check(
            decodedUnknownReasonDenial.reason == .declined
                && decodedUnknownReasonDenial.requestID == denialRequestID
                && decodedUnknownReasonDenial.pairingRequestID == denialPairingID,
            "SessionDenial with unknown reason decodes safely as .declined"
        )

        // MARK: - changeDuringTerminationIsIgnored

        var authorizer = SessionAuthorizer()
        let connectionID = UUID()
        let pairingRequestID = UUID()

        try authorizer.activate(
            connectionID: connectionID,
            pairingRequestID: pairingRequestID
        )

        let sessionRequest = SessionRequest(
            version: 1,
            requestID: UUID(),
            pairingRequestID: pairingRequestID,
            requestedCapabilities: .all
        )

        try authorizer.receive(
            sessionRequest,
            on: connectionID
        )

        let grant = try authorizer.approve(
            requestID: sessionRequest.requestID,
            on: connectionID,
            capabilities: [.videoStreaming]
        )

        try authorizer.acknowledgeGrant(
            grant,
            on: connectionID
        )

        let termination = try authorizer.beginTermination(
            on: connectionID
        )

        let rawChangeMessage = StreamMessage(
            type: .permissionChangeRequest,
            flags: [],
            sequenceNumber: 1,
            timestamp: 0,
            payload: try permReq.serialize()
        )

        let wrappedChangeMessage = try SessionMessageGate.wrapOutgoing(
            rawChangeMessage,
            localRole: .client,
            connectionID: connectionID,
            authorizedConnectionID: connectionID,
            grant: grant
        )

        try check(
            authorizer.isDrainingEndedSession(
                wrappedChangeMessage,
                on: connectionID
            ),
            "changeDuringTerminationIsIgnored: SessionAuthorizer in .terminating drains wrapped permissionChangeRequest"
        )

        let wrongSessionChangeMessage = StreamMessage(
            type: .permissionChangeRequest,
            flags: [],
            sequenceNumber: 2,
            timestamp: 0,
            payload: SessionPayload(
                sessionID: UUID(),
                payload: try permReq.serialize()
            ).serialize()
        )

        try check(
            !authorizer.isDrainingEndedSession(
                wrongSessionChangeMessage,
                on: connectionID
            ),
            "isDrainingEndedSession rejects permissionChangeRequest with wrong sessionID"
        )

        try authorizer.finishTermination(
            termination,
            on: connectionID
        )

        try check(
            authorizer.isDrainingEndedSession(
                wrappedChangeMessage,
                on: connectionID
            ),
            "straggler after end acknowledgment is drained"
        )

        try check(
            !authorizer.isDrainingEndedSession(
                wrongSessionChangeMessage,
                on: connectionID
            ),
            "after end acknowledgment, other sessions' messages are not drained"
        )

        try check(
            !authorizer.isDrainingEndedSession(
                wrappedChangeMessage,
                on: connectionID,
                now: .now + .seconds(3)
            ),
            "stragglers stop draining after the window"
        )

        print("[SessionControlMessages] ALL CHECKS PASSED")
    }
}
