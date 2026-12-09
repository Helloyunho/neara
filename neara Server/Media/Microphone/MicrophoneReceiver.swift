//
//  MicrophoneReceiver.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import os

/// Decodes the iPad's Opus microphone frames and hands the PCM to a sink.
///
/// Frames arrive as QUIC datagrams, so they can be lost, duplicated or
/// reordered: stale ones are dropped and short gaps are concealed with
/// Opus packet loss concealment, as the iPad's playback pipeline does.
@MainActor final class MicrophoneReceiver {
    // MARK: - Private Properties

    private static let maximumConcealedFramesPerGap = 3

    private let sink: any MicrophoneSink
    private var decoder: OpusAudioDecoder?
    private var lastSequenceNumber: UInt32?
    private var receivedFrames = 0

    // MARK: - Initialization

    init(sink: any MicrophoneSink) { self.sink = sink }

    // MARK: - Methods

    /// Returns false for a configuration this receiver cannot decode.
    @discardableResult func configure(with payload: Data) -> Bool {
        guard let configuration = AudioConfiguration.deserialize(payload), configuration.isOpus,
            configuration.sampleRate == 48_000, configuration.channelCount == 1
        else {
            let parsed = AudioConfiguration.deserialize(payload)
            NearaLog.audio.error(
                "Rejected microphone configuration: payload=\(payload.count, privacy: .public) bytes parsed=\(parsed != nil, privacy: .public) rate=\(parsed?.sampleRate ?? 0, privacy: .public) channels=\(parsed?.channelCount ?? 0, privacy: .public) opus=\(parsed?.isOpus ?? false, privacy: .public)"
            )
            return false
        }

        // A repeated identical configuration must not reset the decoder mid-stream.
        if decoder != nil { return true }

        do {
            decoder = try OpusAudioDecoder(
                sampleRate: Int32(configuration.sampleRate),
                channelCount: Int32(configuration.channelCount))
        } catch {
            NearaLog.audio.error(
                "Microphone decoder failed: \(String(describing: error), privacy: .public)")
            return false
        }

        lastSequenceNumber = nil

        NearaLog.audio.info("Microphone receiver configured")

        return true
    }

    func receive(_ message: StreamMessage) {
        guard let decoder else {
            NearaLog.audio.debug("Microphone frame before configuration; dropped")
            return
        }

        receivedFrames += 1
        if receivedFrames == 1 || receivedFrames % 500 == 0 {
            NearaLog.audio.info(
                "Microphone frames received: \(self.receivedFrames, privacy: .public)"
            )
        }

        if let last = lastSequenceNumber {
            let delta = message.sequenceNumber &- last

            // Duplicate or older than what was already played.
            guard delta != 0, delta < 0x8000_0000 else { return }

            for _ in 0..<min(Int(delta - 1), Self.maximumConcealedFramesPerGap) {
                if let concealed = try? decoder.decodePLC() { sink.push(concealed.samples) }
            }
        }

        lastSequenceNumber = message.sequenceNumber

        guard let decoded = try? decoder.decode(message.payload) else { return }

        sink.push(decoded.samples)
    }

    func stop() {
        sink.stop()
        decoder = nil
        lastSequenceNumber = nil
    }
}
