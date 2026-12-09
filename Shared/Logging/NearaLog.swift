//
//  NearaLog.swift
//  neara
//
//  Created by Helloyunho on 12/5/26.
//

import Foundation
import os

nonisolated enum NearaLog {

    private static let subsystem = Bundle.main.bundleIdentifier ?? "xyz.helloyunho.neara"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let session = Logger(subsystem: subsystem, category: "session")
    static let network = Logger(subsystem: subsystem, category: "network")
    static let pairing = Logger(subsystem: subsystem, category: "pairing")
    static let security = Logger(subsystem: subsystem, category: "security")
    static let video = Logger(subsystem: subsystem, category: "video")
    static let audio = Logger(subsystem: subsystem, category: "audio")
    static let display = Logger(subsystem: subsystem, category: "display")
    static let input = Logger(subsystem: subsystem, category: "input")
    static let stats = Logger(subsystem: subsystem, category: "stats")
}
