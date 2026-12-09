//
//  AudioConfiguration.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

struct AudioConfiguration: Equatable, Sendable {
    // MARK: - Private Properties

    private static let opusHeadSignature = Data("OpusHead".utf8)

    // MARK: - Properties

    static let supportedSampleRates: Set<UInt32> = [44100, 48000]
    static let maximumMagicCookieSize = 64

    let sampleRate: UInt32
    let channelCount: UInt8
    let magicCookie: Data

    var isOpus: Bool {
        magicCookie.count >= 19 && magicCookie.starts(with: Self.opusHeadSignature)
    }

    // MARK: - Methods

    /// Builds an RFC 7845 OpusHead magic cookie so Opus rides inside
    /// the existing `AudioConfiguration` wire format.
    static func opus(sampleRate: UInt32 = 48_000, channelCount: UInt8 = 2) -> Self {
        var head = Data(capacity: 19)
        head.append(opusHeadSignature)  // 8 bytes: "OpusHead"
        head.append(1)  // version
        head.append(channelCount)  // channel count
        head.append(contentsOf: [0x38, 0x01])  // pre-skip: 312 samples LE
        var rateLE = sampleRate.littleEndian
        withUnsafeBytes(of: &rateLE) { head.append(contentsOf: $0) }
        head.append(contentsOf: [0x00, 0x00])  // output gain: 0 dB
        head.append(0)  // channel mapping family: 0 (RTP/mono/stereo)
        return Self(sampleRate: sampleRate, channelCount: channelCount, magicCookie: head)
    }

    static func deserialize(_ data: Data) -> Self? {
        var reader = BinaryReader(data: data)

        guard let sampleRate = reader.readBE(UInt32.self),
            let channelCount = reader.readBE(UInt8.self),
            let cookieLength = reader.readBE(UInt16.self)
        else { return nil }

        guard supportedSampleRates.contains(sampleRate), (1...2).contains(channelCount),
            cookieLength >= 1, cookieLength <= maximumMagicCookieSize,
            let cookieSlice = reader.readBytes(Int(cookieLength)), reader.remaining == 0
        else { return nil }

        return Self(
            sampleRate: sampleRate, channelCount: channelCount, magicCookie: Data(cookieSlice))
    }

    func serialize() -> Data {
        var result = Data()
        result.appendBE(sampleRate)
        result.appendBE(channelCount)
        result.appendBE(UInt16(magicCookie.count))
        result.append(magicCookie)
        return result
    }
}
