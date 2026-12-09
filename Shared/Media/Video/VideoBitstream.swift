//
//  VideoBitstream.swift
//  neara
//
//  Created by Helloyunho on 11/29/26.
//

import CoreMedia

nonisolated func extractData(from sampleBuffer: CMSampleBuffer) -> Data? {
    guard let blockBuffer = sampleBuffer.dataBuffer else { return nil }

    let length = CMBlockBufferGetDataLength(blockBuffer)
    guard length > 0 else { return nil }

    var data = Data(count: length)

    let status = data.withUnsafeMutableBytes {
        CMBlockBufferCopyDataBytes(
            blockBuffer, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
    }

    guard status == noErr else { return nil }

    return data
}

nonisolated struct NALUnit {
    let data: Data

    /// H.264 NAL unit type (5 bits).
    var type: UInt8 { data[data.startIndex] & 0x1F }

    /// HEVC NAL unit type (6 bits from the first byte of the 2-byte header).
    var hevcType: UInt8 { (data[data.startIndex] >> 1) & 0x3F }

    func isKeyframe(codec: VideoCodec) -> Bool {
        switch codec {
        case .h264: return type == 5
        case .hevc, .hevc10Bit, .hevc42210:
            guard data.count >= 2 else { return false }
            return (19...21).contains(hevcType)
        }
    }
}

nonisolated func parseNALUnits(_ data: Data, lengthSize: Int) -> [NALUnit]? {
    guard [1, 2, 4].contains(lengthSize), !data.isEmpty else { return nil }

    var i = data.startIndex
    var result = [NALUnit]()

    while i < data.endIndex {
        guard data.endIndex - i >= lengthSize else { return nil }

        var length = 0
        for _ in 0..<lengthSize {
            length = (length << 8) | Int(data[i])
            i += 1
        }

        guard length > 0, length <= data.endIndex - i else { return nil }

        let payload = data[i..<(i + length)]
        result.append(NALUnit(data: payload))

        i += length
    }

    return result
}
