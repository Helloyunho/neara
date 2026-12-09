//
//  BinaryCoding.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

nonisolated struct BinaryReader {

    let data: Data

    private(set) var offset: Int = 0
    var remaining: Int { data.count - offset }

    init(data: Data) { self.data = data }

    mutating func readBE<T: FixedWidthInteger>(_ type: T.Type) -> T? {
        let size = MemoryLayout<T>.size

        guard remaining >= size else { return nil }

        let value = data.withUnsafeBytes { buffer in
            buffer.loadUnaligned(fromByteOffset: offset, as: T.self)
        }

        offset += size

        return T(bigEndian: value)
    }

    mutating func readBytes(_ count: Int) -> Data? {
        guard count >= 0, count <= remaining else { return nil }
        let result = data[(data.startIndex + offset)..<(data.startIndex + offset + count)]
        offset += count
        return result
    }
}

nonisolated extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        var value = value.bigEndian

        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }

    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var value = value.littleEndian

        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
