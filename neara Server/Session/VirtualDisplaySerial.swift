//
//  VirtualDisplaySerial.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation

/// Serial numbers for neara's virtual displays.
///
/// macOS remembers where a display sits in Displays settings by its
/// vendor, product and serial number. A session display takes its serial
/// from the iPad's certificate fingerprint, so the same iPad always comes
/// back as the same monitor, in the place the user left it.
enum VirtualDisplaySerial {
    private static var nextCounter: UInt32 = 1

    /// Session serials have the top bit set; the per-launch counter for
    /// manual displays stays below it, so the two never collide.
    static let deviceBit: UInt32 = 0x8000_0000

    /// A stable serial for the iPad with this fingerprint: the first four
    /// bytes, big-endian, with the top bit set.
    static func forDevice(fingerprint: Data) -> UInt32 {
        let value = fingerprint.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return value | deviceBit
    }

    /// The next serial for a display that belongs to no iPad, counting
    /// from 1 and staying below `deviceBit`.
    static func nextUnassigned() -> UInt32 {
        let serial = nextCounter
        nextCounter = nextCounter + 1 >= deviceBit ? 1 : nextCounter + 1
        return serial
    }
}
