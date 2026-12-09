//
//  VideoCodecNegotiator.swift
//  neara
//
//  Created by Helloyunho on 12/7/26.
//

import CoreMedia
import Foundation
import VideoToolbox

extension VideoCodec {
    // MARK: - Properties

    /// Default preference order from highest fidelity/efficiency to broadest compatibility.
    nonisolated static let preferredOrder: [VideoCodec] = [.hevc42210, .hevc10Bit, .hevc, .h264]

    nonisolated var isHEVCFamily: Bool {
        switch self {
        case .h264: return false
        case .hevc, .hevc10Bit, .hevc42210: return true
        }
    }

    nonisolated var cmCodecType: CMVideoCodecType {
        switch self {
        case .h264: return kCMVideoCodecType_H264
        case .hevc, .hevc10Bit, .hevc42210: return kCMVideoCodecType_HEVC
        }
    }

    nonisolated var displayName: String {
        switch self {
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        case .hevc10Bit: return "HEVC 10-bit"
        case .hevc42210: return "HEVC 4:2:2"
        }
    }
}

enum VideoCodecCapabilities {
    // MARK: - Methods

    /// Hardware-accelerated video decoders available on this device, ordered by preference.
    static func supportedDecodeCodecs() -> [VideoCodec] {
        let supported = VideoCodec.preferredOrder.filter { codec in
            VTIsHardwareDecodeSupported(codec.cmCodecType)
        }
        return supported.isEmpty ? [.h264] : supported
    }

    #if os(macOS)
        private static func supportsHardwareHEVCProfile(_ profileLevel: CFString) -> Bool {
            var session: VTCompressionSession?
            let spec: [CFString: Any] = [
                kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
                kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true,
            ]
            let createStatus = VTCompressionSessionCreate(
                allocator: nil, width: 1920, height: 1080, codecType: kCMVideoCodecType_HEVC,
                encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil,
                compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                compressionSessionOut: &session)
            guard createStatus == noErr, let session else { return false }
            defer { VTCompressionSessionInvalidate(session) }

            let profileStatus = VTSessionSetProperty(
                session, key: kVTCompressionPropertyKey_ProfileLevel, value: profileLevel)
            guard profileStatus == noErr else { return false }

            return VTCompressionSessionPrepareToEncodeFrames(session) == noErr
        }

        /// Hardware-accelerated video encoders available on this Mac, ordered by preference.
        static func supportedEncodeCodecs() -> [VideoCodec] {
            var listRef: CFArray?
            let status = VTCopyVideoEncoderList(nil, &listRef)
            guard status == noErr, let entries = listRef as? [[String: Any]] else {
                return VideoCodec.preferredOrder
            }

            var hardwareTypes = Set<CMVideoCodecType>()
            for entry in entries {
                guard
                    let isHardware = entry[kVTVideoEncoderList_IsHardwareAccelerated as String]
                        as? Bool, isHardware,
                    let rawType = entry[kVTVideoEncoderList_CodecType as String] as? NSNumber
                else { continue }
                hardwareTypes.insert(CMVideoCodecType(rawType.uint32Value))
            }

            let supported = VideoCodec.preferredOrder.filter { codec in
                guard hardwareTypes.contains(codec.cmCodecType) else { return false }
                switch codec {
                case .hevc42210:
                    return supportsHardwareHEVCProfile(kVTProfileLevel_HEVC_Main42210_AutoLevel)
                case .hevc10Bit:
                    return supportsHardwareHEVCProfile(kVTProfileLevel_HEVC_Main10_AutoLevel)
                case .hevc, .h264:
                    return true
                }
            }
            return supported.isEmpty ? [.h264] : supported
        }
    #endif
}

enum VideoCodecNegotiator {
    // MARK: - Methods

    /// Returns the ordered list of mutually supported codecs (highest priority first).
    ///
    /// When `clientSupported` is `nil` (older client that doesn't advertise codecs),
    /// falls back to the server's supported codecs in preference order.
    static func negotiatedCandidates(
        clientSupported: [VideoCodec]?, serverSupported: [VideoCodec]
    ) -> [VideoCodec] {
        let serverSet = Set(serverSupported)
        guard !serverSet.isEmpty else { return [.h264] }

        guard let clientSupported, !clientSupported.isEmpty else {
            return serverSupported
        }

        var seen = Set<VideoCodec>()
        let mutual = clientSupported.filter { codec in
            guard serverSet.contains(codec), !seen.contains(codec) else { return false }
            seen.insert(codec)
            return true
        }

        return mutual.isEmpty ? [.h264] : mutual
    }

    static func selectCodec(
        clientSupported: [VideoCodec]?, serverSupported: [VideoCodec]
    ) -> VideoCodec {
        negotiatedCandidates(clientSupported: clientSupported, serverSupported: serverSupported)
            .first ?? .h264
    }
}
