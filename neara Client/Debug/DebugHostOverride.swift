//
//  DebugHostOverride.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation

/// Debug only: replaces the host address taken from a pairing code or a
/// remembered Mac. The Mac's card still carries a hard-coded Tailscale
/// address, which the Simulator (running on that same Mac) cannot reach.
/// Set with:
/// `xcrun simctl spawn <udid> defaults write xyz.helloyunho.neara-client
/// neara.debug.hostOverride 127.0.0.1`
enum DebugHostOverride {
    static func resolve(_ host: String) -> String {
        #if DEBUG
            if let override = UserDefaults.standard.string(forKey: "neara.debug.hostOverride"),
                !override.isEmpty
            {
                return override
            }
        #endif
        return host
    }
}
