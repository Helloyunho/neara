//
//  MicrophoneTest.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct MicrophoneCapabilityTest {
    @Test func microphoneIsKnownButNeverImplicit() {
        #expect(SessionCapabilities.known.contains(.microphone))
        #expect(!SessionCapabilities.all.contains(.microphone))
        #expect(throws: Never.self) { try SessionCapabilities([.videoStreaming, .microphone]).validate() }
    }

    @Test func microphoneNeedsApprovalBeyondTheSavedGrant() throws {
        let decision = try PermissionCeiling.decide(
            requested: [.videoStreaming, .microphone], savedGrant: [.videoStreaming])

        guard case .needsApproval(_, let extra) = decision else {
            Issue.record("Expected an approval prompt")
            return
        }

        #expect(extra == .microphone)
    }

    @Test func savedGrantAppliesWithoutPrompt() throws {
        let decision = try PermissionCeiling.decide(
            requested: [.videoStreaming, .microphone], savedGrant: [.videoStreaming, .microphone])

        guard case .apply(let applied) = decision else {
            Issue.record("Expected the request to apply")
            return
        }

        #expect(applied.contains(.microphone))
    }
}

@Suite struct MicrophoneMessageGateTest {
    private let connectionID = UUID()

    private func grant(_ capabilities: SessionCapabilities) -> SessionGrant {
        SessionGrant(
            version: 1, sessionID: UUID(), requestID: UUID(), pairingRequestID: UUID(),
            grantedCapabilities: capabilities)
    }

    private func frame(payloadSize: Int = 80) -> StreamMessage {
        StreamMessage(
            type: .microphoneFrame, flags: [], sequenceNumber: 1, timestamp: 0,
            payload: Data(count: payloadSize))
    }

    private func wrap(_ message: StreamMessage, role: DeviceRole, grant: SessionGrant) throws
        -> StreamMessage
    {
        try SessionMessageGate.wrapOutgoing(
            message, localRole: role, connectionID: connectionID,
            authorizedConnectionID: connectionID, grant: grant)
    }

    @Test func clientFrameRoundTripsWhenGranted() throws {
        let grant = grant([.videoStreaming, .microphone])
        let original = frame()

        let wrapped = try wrap(original, role: .client, grant: grant)
        let unwrapped = try SessionMessageGate.unwrapIncoming(
            wrapped, localRole: .host, connectionID: connectionID,
            authorizedConnectionID: connectionID, grant: grant)

        #expect(unwrapped == original)
    }

    @Test func frameIsRejectedWithoutTheCapability() throws {
        let granted = grant([.videoStreaming, .microphone])
        let revoked = grant([.videoStreaming])
        let wrapped = try wrap(frame(), role: .client, grant: granted)

        #expect(throws: (any Error).self) { _ = try wrap(frame(), role: .client, grant: revoked) }

        // A frame already in flight when the Mac revokes the grant.
        #expect(throws: (any Error).self) {
            _ = try SessionMessageGate.unwrapIncoming(
                wrapped, localRole: .host, connectionID: connectionID,
                authorizedConnectionID: connectionID, grant: revoked)
        }
    }

    @Test func hostCannotSendMicrophoneAudio() {
        let grant = grant([.videoStreaming, .microphone])

        #expect(throws: (any Error).self) { _ = try wrap(frame(), role: .host, grant: grant) }
    }

    @Test func oversizedFrameIsRejected() {
        let grant = grant([.videoStreaming, .microphone])

        #expect(throws: (any Error).self) {
            _ = try wrap(frame(payloadSize: 8 * 1024), role: .client, grant: grant)
        }
    }

    @Test func configurationIsGatedLikeFrames() throws {
        let configuration = StreamMessage(
            type: .microphoneConfiguration, flags: [], sequenceNumber: 0, timestamp: 0,
            payload: AudioConfiguration.opus(sampleRate: 48_000, channelCount: 1).serialize())

        #expect(
            throws: (any Error).self
        ) { _ = try wrap(configuration, role: .client, grant: grant([.videoStreaming])) }

        #expect(
            throws: Never.self
        ) { _ = try wrap(configuration, role: .client, grant: grant([.videoStreaming, .microphone])) }
    }

    @Test func microphoneFramesTravelAsDatagrams() {
        #expect(MessageLane(.microphoneFrame) == .microphone)
        #expect(MessageLane(.microphoneConfiguration) == .control)
    }
}

@Suite struct MicrophoneReceiverTest {
    @MainActor private final class RecordingSink: MicrophoneSink {
        private(set) var pushes: [[Float]] = []

        func push(_ samples: [Float]) { pushes.append(samples) }

        func stop() {}
    }

    private func packet(_ encoder: OpusAudioEncoder) throws -> Data {
        let tone = (0..<OpusAudioEncoder.samplesPerFrame).map {
            Float(sin(Double($0) * 0.1)) * 0.5
        }

        return try tone.withUnsafeBufferPointer { try encoder.encode(interleavedFloat32: $0) }[0]
    }

    private func message(_ sequence: UInt32, _ payload: Data) -> StreamMessage {
        StreamMessage(
            type: .microphoneFrame, flags: [], sequenceNumber: sequence, timestamp: 0,
            payload: payload)
    }

    @MainActor @Test func decodesFramesAndConcealsShortGaps() throws {
        let sink = RecordingSink()
        let receiver = MicrophoneReceiver(sink: sink)
        let encoder = try OpusAudioEncoder(sampleRate: 48_000, channelCount: 1)

        #expect(
            receiver.configure(
                with: AudioConfiguration.opus(sampleRate: 48_000, channelCount: 1).serialize()))

        receiver.receive(message(10, try packet(encoder)))
        #expect(sink.pushes.count == 1)
        #expect(sink.pushes[0].count == OpusAudioEncoder.samplesPerFrame)

        // Frames 11 and 12 were lost: two concealed frames plus the decoded one.
        receiver.receive(message(13, try packet(encoder)))
        #expect(sink.pushes.count == 4)
    }

    @MainActor @Test func dropsDuplicateAndStaleFrames() throws {
        let sink = RecordingSink()
        let receiver = MicrophoneReceiver(sink: sink)
        let encoder = try OpusAudioEncoder(sampleRate: 48_000, channelCount: 1)

        receiver.configure(
            with: AudioConfiguration.opus(sampleRate: 48_000, channelCount: 1).serialize())

        receiver.receive(message(20, try packet(encoder)))
        receiver.receive(message(20, try packet(encoder)))
        receiver.receive(message(19, try packet(encoder)))

        #expect(sink.pushes.count == 1)
    }

    @MainActor @Test func rejectsStereoAndFramesBeforeConfiguration() throws {
        let sink = RecordingSink()
        let receiver = MicrophoneReceiver(sink: sink)
        let encoder = try OpusAudioEncoder(sampleRate: 48_000, channelCount: 1)

        receiver.receive(message(1, try packet(encoder)))
        #expect(sink.pushes.isEmpty)

        #expect(!receiver.configure(with: AudioConfiguration.opus().serialize()))
        #expect(!receiver.configure(with: Data()))
    }
}
