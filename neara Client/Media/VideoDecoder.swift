//
//  VideoDecoder.swift
//  neara
//
//  Created by Helloyunho on 11/29/26.
//

import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox
import os

nonisolated final class VideoDecoder: @unchecked Sendable {
    // MARK: - Private Properties

    private var session: VTDecompressionSession?
    private var sessionCodec: VideoCodec?
    private let submissionLock = NSLock()

    private var closed = false

    // MARK: - Private Methods

    private static func outputPixelFormat(for codec: VideoCodec) -> OSType {
        switch codec {
        case .hevc42210: return kCVPixelFormatType_422YpCbCr10BiPlanarFullRange
        case .hevc10Bit: return kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        case .hevc, .h264: return kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }
    }

    private func createSession(formatDescription: CMVideoFormatDescription, codec: VideoCodec)
        -> OSStatus
    {
        let specification: [CFString: Any] = [
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true
        ]
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: Self.outputPixelFormat(for: codec),
            kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:],
        ]

        let status = VTDecompressionSessionCreate(
            allocator: nil, formatDescription: formatDescription,
            decoderSpecification: specification as CFDictionary,
            imageBufferAttributes: attributes as CFDictionary, outputCallback: nil,
            decompressionSessionOut: &session)
        guard status == noErr, let session else { return status }

        sessionCodec = codec
        // Decode each frame as soon as it arrives rather than at playback pace.
        _ = VTSessionSetProperty(
            session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        return status
    }

    // MARK: - Properties

    var onDecodedFrame: ((CVPixelBuffer) -> Void)?
    var onDecodedFrameWithTimestamp: ((CVPixelBuffer, UInt64?) -> Void)?
    var onDecodeFailure: (() -> Void)?

    // MARK: - Lifecycle

    deinit { shutdown() }

    // MARK: - Methods

    /// Decodes one frame. `completion` reports whether it decoded,
    /// after the frame callbacks, from the decoder's thread.
    func decode(
        _ sampleBuffer: CMSampleBuffer, codec: VideoCodec = .hevc, hostTimestamp: UInt64? = nil,
        completion: ((Bool) -> Void)? = nil
    ) {
        submissionLock.lock()
        defer { submissionLock.unlock() }

        guard !closed, let format = sampleBuffer.formatDescription else { return }

        if let session,
            sessionCodec != codec
                || !VTDecompressionSessionCanAcceptFormatDescription(
                    session, formatDescription: format)
        {
            VTDecompressionSessionWaitForAsynchronousFrames(session)

            VTDecompressionSessionInvalidate(session)

            self.session = nil
            self.sessionCodec = nil
        }

        if session == nil {
            let status = createSession(formatDescription: format, codec: codec)

            guard status == noErr else {
                NearaLog.video.error("Decoder creation failed: \(status, privacy: .public)")
                completion?(false)
                onDecodeFailure?()

                return
            }
        }

        guard let session else { return }

        let callback = onDecodedFrame
        let timestampedCallback = onDecodedFrameWithTimestamp
        let failureCallback = onDecodeFailure

        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sampleBuffer,
            flags: [._EnableAsynchronousDecompression], infoFlagsOut: nil
        ) { status, flags, imageBuffer, _, _ in
            guard status == noErr, let imageBuffer else {
                NearaLog.video.error(
                    "Decoding failed: status=\(status, privacy: .public) flags=\(flags.rawValue, privacy: .public)"
                )

                completion?(false)
                failureCallback?()
                return
            }

            callback?(imageBuffer)
            timestampedCallback?(imageBuffer, hostTimestamp)
            completion?(true)
        }

        if status != noErr {
            completion?(false)
            NearaLog.video.error("Failed to submit frame: \(status, privacy: .public)")
            failureCallback?()
        }
    }

    func shutdown() {
        submissionLock.lock()

        guard !closed else {
            submissionLock.unlock()
            return
        }

        closed = true

        let oldSession = session
        session = nil

        submissionLock.unlock()

        guard let oldSession else { return }

        VTDecompressionSessionWaitForAsynchronousFrames(oldSession)

        VTDecompressionSessionInvalidate(oldSession)
    }
}
