//
//  SessionMicrophoneSender.swift
//  neara Client
//
//  Created by Helloyunho on 12/8/26.
//

import AVFoundation
import Foundation
import os

/// Converts captured microphone buffers to 48 kHz mono and encodes them
/// into 10 ms Opus packets.
///
/// Runs entirely on the audio engine's tap thread, which is why it is
/// `nonisolated` and owns all of its mutable state.
nonisolated final class MicrophoneEncoder: @unchecked Sendable {
    // MARK: - Private Properties

    private static let maximumConvertedFrames: AVAudioFrameCount = 8_192

    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let outputBuffer: AVAudioPCMBuffer
    private let encoder: OpusAudioEncoder
    private let inputSampleRate: Double
    private let emit: @Sendable (Data) -> Void

    // MARK: - Initialization

    init(inputFormat: AVAudioFormat, emit: @escaping @Sendable (Data) -> Void) throws {
        guard
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Double(OpusAudioEncoder.defaultSampleRate),
                channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: inputFormat, to: outputFormat),
            let outputBuffer = AVAudioPCMBuffer(
                pcmFormat: outputFormat, frameCapacity: Self.maximumConvertedFrames)
        else { throw MicrophoneError.unsupportedInputFormat }

        self.converter = converter
        self.outputFormat = outputFormat
        self.outputBuffer = outputBuffer
        self.inputSampleRate = inputFormat.sampleRate
        self.encoder = try OpusAudioEncoder(
            sampleRate: OpusAudioEncoder.defaultSampleRate, channelCount: 1)
        self.emit = emit
    }

    // MARK: - Methods

    /// A sink node delivers the hardware's own small I/O buffers, unlike an
    /// input tap, which batches at least 100 ms and would add that much delay.
    func makeSinkNode(inputFormat: AVAudioFormat) -> AVAudioSinkNode {
        AVAudioSinkNode { [self] _, frameCount, audioBufferList in
            guard
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: inputFormat, bufferListNoCopy: audioBufferList)
            else { return noErr }

            buffer.frameLength = frameCount
            process(buffer)

            return noErr
        }
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        outputBuffer.frameLength = 0

        var consumed = false
        var conversionError: NSError?

        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, inputStatus in
            // Hands the tap buffer over once; `.noDataNow` keeps the
            // converter's resampling state for the next buffer.
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }

            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }

        guard status != .error, conversionError == nil, outputBuffer.frameLength > 0,
            let channel = outputBuffer.floatChannelData?[0]
        else { return }

        let samples = UnsafeBufferPointer(start: channel, count: Int(outputBuffer.frameLength))

        guard let packets = try? encoder.encode(interleavedFloat32: samples) else { return }

        for packet in packets { emit(packet) }
    }
}

enum MicrophoneError: Error, Equatable {
    case permissionDenied
    case unsupportedInputFormat
    case engineFailed(String)
}

/// Captures the iPad microphone and streams it to the Mac as Opus
/// datagrams while the session holds `.microphone`.
@MainActor final class SessionMicrophoneSender {
    // MARK: - Private Properties

    private let connection: NearaConnection
    private let grant: SessionGrant
    private let onFailure: (MicrophoneError) -> Void

    // Audio is loss-tolerant: a full budget drops a frame instead of ending the session.
    private let budget = VideoSubmissionBudget(limit: 32)
    private let clock = ContinuousClock()
    private let startedAt: ContinuousClock.Instant

    private var engine: AVAudioEngine?
    private var sinkNode: AVAudioSinkNode?
    private var configurationObserver: NSObjectProtocol?
    private var sentFrames = 0
    private var sequenceNumber: UInt32 = 0
    private var startTask: Task<Void, Never>?
    private var closed = false

    // MARK: - Private Methods

    private func makeMessage(type: MessageType, payload: Data) -> StreamMessage {
        let components = startedAt.duration(to: clock.now).components
        let timestamp =
            UInt64(max(0, components.seconds)) * 1_000_000 + UInt64(max(0, components.attoseconds))
            / 1_000_000_000_000

        defer { sequenceNumber &+= 1 }

        return StreamMessage(
            type: type, flags: [], sequenceNumber: sequenceNumber, timestamp: timestamp,
            payload: payload)
    }

    private func transmit(_ message: StreamMessage, ticket: VideoSubmissionBudget.Ticket?) {
        do {
            let authorized = try SessionMessageGate.wrapOutgoing(
                message, localRole: .client, connectionID: context.connectionID,
                authorizedConnectionID: context.connectionID, grant: grant)

            connection.sendSessionData(authorized.serialize(), context: context, ticket: ticket)
        } catch {
            ticket?.finish()

            fail(.engineFailed("Microphone authorization failed: \(error)"))
        }
    }

    private func sendFrame(_ packet: Data) {
        guard isActive, let ticket = budget.acquire() else { return }

        sentFrames += 1
        if sentFrames == 1 || sentFrames % 500 == 0 {
            NearaLog.audio.info("Microphone frames sent: \(self.sentFrames, privacy: .public)")
        }

        transmit(makeMessage(type: .microphoneFrame, payload: packet), ticket: ticket)
    }

    private func begin() async {
        guard await AVAudioApplication.requestRecordPermission() else {
            fail(.permissionDenied)
            return
        }

        guard isActive else { return }

        do {
            try SessionAudioRoute.setMicrophoneActive(true)

            let engine = AVAudioEngine()
            let inputFormat = engine.inputNode.outputFormat(forBus: 0)

            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                throw MicrophoneError.unsupportedInputFormat
            }

            // The sink runs on the audio thread, so hop to the main actor only to send.
            let encoder = try MicrophoneEncoder(inputFormat: inputFormat) { [weak self] packet in
                Task { @MainActor [weak self] in self?.sendFrame(packet) }
            }

            // The Mac decodes against this; frames that beat it are dropped there.
            transmit(
                makeMessage(
                    type: .microphoneConfiguration,
                    payload: AudioConfiguration.opus(sampleRate: 48_000, channelCount: 1)
                        .serialize()), ticket: nil)

            let sinkNode = encoder.makeSinkNode(inputFormat: inputFormat)

            engine.attach(sinkNode)
            try engine.connectNode(engine.inputNode, to: sinkNode, format: inputFormat)

            // A route change (headset plugged, call interruption) stops the engine.
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.restartEngine() }
            }

            engine.prepare()
            try engine.start()

            self.engine = engine
            self.sinkNode = sinkNode

            NearaLog.audio.info("Microphone capture started")
        } catch let error as MicrophoneError {
            fail(error)
        } catch {
            fail(.engineFailed(String(describing: error)))
        }
    }

    private func restartEngine() {
        guard isActive, let engine, !engine.isRunning else { return }

        do { try engine.start() } catch { fail(.engineFailed(String(describing: error))) }
    }

    private func fail(_ error: MicrophoneError) {
        guard !closed else { return }

        close()
        onFailure(error)
    }

    // MARK: - Properties

    let scope: SessionWorkScope

    var context: SessionContext { scope.context }

    var isActive: Bool { !closed && scope.isActive }

    // MARK: - Initialization

    init(
        scope: SessionWorkScope, connection: NearaConnection, grant: SessionGrant,
        onFailure: @escaping (MicrophoneError) -> Void
    ) {
        self.scope = scope
        self.connection = connection
        self.grant = grant
        self.onFailure = onFailure
        self.startedAt = ContinuousClock().now
    }

    // MARK: - Methods

    func start() { startTask = Task { @MainActor [weak self] in await self?.begin() } }

    func close() {
        guard !closed else { return }

        closed = true

        startTask?.cancel()

        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil

        engine?.stop()

        if let sinkNode { engine?.detach(sinkNode) }

        sinkNode = nil
        engine = nil

        budget.close()

        // Hand the audio session back to playback only.
        try? SessionAudioRoute.setMicrophoneActive(false)
    }
}
