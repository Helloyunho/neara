//
//  VideoEncoder.swift
//  neara
//
//  Created by Helloyunho on 11/29/26.
//

import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox
import os

/// Per-frame instructions for the encoder.
nonisolated struct VideoEncodeRequest: Equatable, Sendable {
    /// Start a new chain with a keyframe.
    var forceKeyframe = false

    /// Encode a recovery point: a predicted frame that references only
    /// acknowledged long-term references. Needs `supportsLongTermReferences`.
    var forceLongTermRefresh = false

    /// Long-term reference tokens the iPad confirmed it decoded since the last request.
    var acknowledgedTokens: [Int] = []
}

/// One frame out of the encoder.
nonisolated struct EncodedVideoFrame {
    let sampleBuffer: CMSampleBuffer

    /// Encoded with `forceLongTermRefresh`.
    let isRecoveryPoint: Bool

    /// The token the iPad must acknowledge before this frame may be
    /// used as a long-term reference; nil when it can't be one.
    let longTermReferenceToken: Int?
}

enum VideoEncoderError: Error {
    case invalidConfiguration
    case sessionCreationFailed(OSStatus)
    case propertySetFailed(String, OSStatus)
    case prepareFailed(OSStatus)
}

nonisolated final class VideoEncoder: @unchecked Sendable {
    // MARK: - Private Properties

    private let submissionBudget = VideoSubmissionBudget(limit: 4)

    private var session: VTCompressionSession?
    private let submissionLock = NSLock()

    private var closed = false

    // MARK: - Properties

    let codec: VideoCodec
    let isHDR: Bool

    /// Whether this encoder accepted long-term references, so recovery
    /// can use `forceLongTermRefresh` instead of a keyframe.
    let supportsLongTermReferences: Bool

    var onEncodedFrame: ((EncodedVideoFrame) -> Void)?

    // MARK: - Initialization

    init(
        width: Int = 1920, height: Int = 1080, frameRate: Int = 30, codec: VideoCodec = .hevc,
        isHDR: Bool = false
    ) throws {
        let effectiveHDR = isHDR && codec.supportsHDR
        self.codec = codec
        self.isHDR = effectiveHDR
        guard width > 0, height > 0, frameRate > 0, let width32 = Int32(exactly: width),
            let height32 = Int32(exactly: height)
        else { throw VideoEncoderError.invalidConfiguration }

        let specification: [CFString: Any] = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true,
        ]

        let codecType: CMVideoCodecType = codec.cmCodecType

        var createdSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: width32, height: height32, codecType: codecType,
            encoderSpecification: specification as CFDictionary, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
            compressionSessionOut: &createdSession)

        guard status == noErr, let createdSession else {
            throw VideoEncoderError.sessionCreationFailed(status)
        }

        let profileLevel: CFString
        switch codec {
        case .h264: profileLevel = kVTProfileLevel_H264_High_AutoLevel
        case .hevc: profileLevel = kVTProfileLevel_HEVC_Main_AutoLevel
        case .hevc10Bit: profileLevel = kVTProfileLevel_HEVC_Main10_AutoLevel
        case .hevc42210: profileLevel = kVTProfileLevel_HEVC_Main42210_AutoLevel
        }

        let properties: [(CFString, CFTypeRef)] = [
            (kVTCompressionPropertyKey_RealTime, kCFBooleanTrue),
            (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse),
            (kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: frameRate)),
            (
                kVTCompressionPropertyKey_AverageBitRate,
                NSNumber(value: AdaptiveBitrateController.initialBitRate)
            ), (kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: frameRate * 5)),
            (kVTCompressionPropertyKey_ProfileLevel, profileLevel),
        ]

        for (key, value) in properties {
            let propertyStatus = VTSessionSetProperty(createdSession, key: key, value: value)

            guard propertyStatus == noErr else {
                VTCompressionSessionInvalidate(createdSession)
                throw VideoEncoderError.propertySetFailed(key as String, propertyStatus)
            }
        }

        // Long-term references let recovery reference a frame the iPad
        // confirmed instead of sending a whole keyframe.
        let ltrStatus = VTSessionSetProperty(
            createdSession, key: kVTCompressionPropertyKey_EnableLTR, value: kCFBooleanTrue)
        supportsLongTermReferences = ltrStatus == noErr

        NearaLog.video.info(
            "Long-term references: \(ltrStatus == noErr ? "on" : "unsupported", privacy: .public) (\(ltrStatus, privacy: .public))"
        )

        // Best-effort hints: speed over quality + explicit color tags
        // (BT.2020 PQ for 10-bit HDR, BT.709 for SDR).
        _ = VTSessionSetProperty(
            createdSession, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality,
            value: kCFBooleanTrue)
        let primaries =
            effectiveHDR
            ? kCVImageBufferColorPrimaries_ITU_R_2020
            : kCVImageBufferColorPrimaries_ITU_R_709_2
        let transfer =
            effectiveHDR
            ? kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ
            : kCVImageBufferTransferFunction_ITU_R_709_2
        let matrix =
            effectiveHDR
            ? kCVImageBufferYCbCrMatrix_ITU_R_2020 : kCVImageBufferYCbCrMatrix_ITU_R_709_2
        _ = VTSessionSetProperty(
            createdSession, key: kVTCompressionPropertyKey_ColorPrimaries, value: primaries)
        _ = VTSessionSetProperty(
            createdSession, key: kVTCompressionPropertyKey_TransferFunction, value: transfer)
        _ = VTSessionSetProperty(
            createdSession, key: kVTCompressionPropertyKey_YCbCrMatrix, value: matrix)

        let prepareStatus = VTCompressionSessionPrepareToEncodeFrames(createdSession)

        guard prepareStatus == noErr else {
            VTCompressionSessionInvalidate(createdSession)
            throw VideoEncoderError.prepareFailed(prepareStatus)
        }

        session = createdSession
    }

    // MARK: - Lifecycle

    deinit { shutdown() }

    // MARK: - Methods

    /// How long the data-rate ceiling is measured over. The ceiling is
    /// hard: a window much shorter than a second makes the encoder drop
    /// whole frames whenever one large frame (a scroll, a new window)
    /// does not fit.
    static let dataRateLimitWindow = 1.0

    /// Retargets the encoder. Average plus a 1.5x data-rate ceiling
    /// over `dataRateLimitWindow` seconds so bursts stay bounded.
    func setTargetBitRate(_ bitsPerSecond: Int) {
        submissionLock.lock()
        defer { submissionLock.unlock() }

        guard !closed, let session else { return }

        let average = VTSessionSetProperty(
            session, key: kVTCompressionPropertyKey_AverageBitRate,
            value: NSNumber(value: bitsPerSecond))

        let window = Self.dataRateLimitWindow
        let bytesPerWindowCeiling = Double(bitsPerSecond) * 1.5 / 8.0 * window

        let limits = VTSessionSetProperty(
            session, key: kVTCompressionPropertyKey_DataRateLimits,
            value: [NSNumber(value: bytesPerWindowCeiling), NSNumber(value: window)] as CFArray)

        if average != noErr || limits != noErr {
            NearaLog.video.warning(
                "Bitrate update failed: average=\(average, privacy: .public) limits=\(limits, privacy: .public)"
            )
        }
    }

    func encode(_ sampleBuffer: CMSampleBuffer, request: VideoEncodeRequest = VideoEncodeRequest())
    {
        submissionLock.lock()
        defer { submissionLock.unlock() }

        guard !closed, let session, let pixelBuffer = sampleBuffer.imageBuffer else { return }
        guard let ticket = submissionBudget.acquire() else { return }

        let callback = onEncodedFrame

        var options: [CFString: Any] = [:]

        if request.forceKeyframe {
            options[kVTEncodeFrameOptionKey_ForceKeyFrame] = kCFBooleanTrue
        }

        let isRecoveryPoint =
            supportsLongTermReferences && request.forceLongTermRefresh && !request.forceKeyframe

        if isRecoveryPoint {
            options[kVTEncodeFrameOptionKey_ForceLTRRefresh] = kCFBooleanTrue
        }

        if supportsLongTermReferences, !request.acknowledgedTokens.isEmpty {
            options[kVTEncodeFrameOptionKey_AcknowledgedLTRTokens] =
                request.acknowledgedTokens.map { NSNumber(value: $0) } as CFArray
        }

        let frameProperties = options.isEmpty ? nil : options as CFDictionary

        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: pixelBuffer,

            presentationTimeStamp: sampleBuffer.presentationTimeStamp,

            duration: sampleBuffer.duration,

            frameProperties: frameProperties, infoFlagsOut: nil
        ) { status, flags, encodedBuffer in
            defer { ticket.finish() }
            guard status == noErr, let encodedBuffer, encodedBuffer.dataBuffer != nil else {
                NearaLog.video.error(
                    "Encoding failed or frame dropped: status=\(status, privacy: .public) flags=\(flags.rawValue, privacy: .public)"
                )

                return
            }

            let attachments =
                (CMSampleBufferGetSampleAttachmentsArray(encodedBuffer, createIfNecessary: false)
                as? [[CFString: Any]])?.first
            let token =
                (attachments?[kVTSampleAttachmentKey_RequireLTRAcknowledgementToken] as? NSNumber)?
                .intValue

            callback?(
                EncodedVideoFrame(
                    sampleBuffer: encodedBuffer, isRecoveryPoint: isRecoveryPoint,
                    longTermReferenceToken: token))
        }

        if status != noErr {
            ticket.finish()

            NearaLog.video.error("Failed to submit frame: \(status, privacy: .public)")
        }
    }

    func shutdown() {
        submissionLock.lock()

        guard !closed else {
            submissionLock.unlock()
            return
        }

        closed = true

        submissionBudget.close()

        let oldSession = session
        session = nil

        submissionLock.unlock()

        guard let oldSession else { return }

        VTCompressionSessionCompleteFrames(oldSession, untilPresentationTimeStamp: .invalid)

        VTCompressionSessionInvalidate(oldSession)
    }
}
