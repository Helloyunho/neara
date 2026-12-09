//
//  VideoReconstructor.swift
//  neara
//
//  Created by Helloyunho on 11/29/26.
//

import CoreMedia
import Foundation
import os

nonisolated final class VideoReconstructor {
    // MARK: - Private Methods

    /// Wraps `data`'s bytes without copying them. The block buffer
    /// keeps the bytes alive until the decoder is done with them.
    private func makeBlockBuffer(from data: Data) -> CMBlockBuffer? {
        guard !data.isEmpty else { return nil }

        let storage = data as NSData
        let retained = Unmanaged.passRetained(storage)

        var source = CMBlockBufferCustomBlockSource(
            version: kCMBlockBufferCustomBlockSourceVersion, AllocateBlock: nil,
            FreeBlock: { refCon, _, _ in
                guard let refCon else { return }
                Unmanaged<NSData>.fromOpaque(refCon).release()
            }, refCon: retained.toOpaque())

        var blockBuffer: CMBlockBuffer?

        let status = CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: UnsafeMutableRawPointer(mutating: storage.bytes),
            blockLength: storage.length, blockAllocator: kCFAllocatorNull,
            customBlockSource: &source, offsetToData: 0, dataLength: storage.length, flags: 0,
            blockBufferOut: &blockBuffer)

        guard status == noErr, let blockBuffer else {
            // The block buffer never took ownership.
            retained.release()
            NearaLog.video.error("Block buffer creation failed: \(status, privacy: .public)")
            return nil
        }

        return blockBuffer
    }

    // MARK: - Properties

    private(set) var formatDescription: CMVideoFormatDescription?

    // MARK: - Methods

    func configure(_ config: VideoConfiguration) -> Bool {
        let minimumParameterSets = config.codec.isHEVCFamily ? 3 : 2
        guard [1, 2, 4].contains(config.nalLengthSize),
            config.parameterSets.count >= minimumParameterSets,
            config.parameterSets.allSatisfy({ !$0.isEmpty })
        else { return false }

        let sizes = config.parameterSets.map(\.count)

        let buffers = config.parameterSets.map { data in
            let pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)

            data.copyBytes(to: pointer, count: data.count)

            return pointer
        }

        defer { for pointer in buffers { pointer.deallocate() } }

        let pointers = buffers.map { UnsafePointer($0) }

        var description: CMVideoFormatDescription?
        let status: OSStatus

        switch config.codec {
        case .h264:
            status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
                parameterSetSizes: sizes, nalUnitHeaderLength: Int32(config.nalLengthSize),
                formatDescriptionOut: &description)

        case .hevc, .hevc10Bit, .hevc42210:
            status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
                parameterSetSizes: sizes, nalUnitHeaderLength: Int32(config.nalLengthSize),
                extensions: nil, formatDescriptionOut: &description)
        }

        guard status == noErr, let description else {
            NearaLog.video.error("Format reconstruction failed: \(status, privacy: .public)")
            return false
        }

        formatDescription = description

        return true
    }

    func reconstruct(_ message: StreamMessage) -> CMSampleBuffer? {
        guard message.type == .videoFrame, let formatDescription,
            let blockBuffer = makeBlockBuffer(from: message.payload),
            let timestamp = Int64(exactly: message.timestamp)
        else { return nil }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: timestamp, timescale: 1_000_000),
            decodeTimeStamp: .invalid)

        var sampleSize = message.payload.count
        var sampleBuffer: CMSampleBuffer?

        let status = CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: blockBuffer, formatDescription: formatDescription,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize, sampleBufferOut: &sampleBuffer)

        guard status == noErr else {
            NearaLog.video.error("Sample reconstruction failed: \(status, privacy: .public)")
            return nil
        }

        return sampleBuffer
    }
}
