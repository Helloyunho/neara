//
//  HostLocalNames.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SystemConfiguration

/// The Mac's own names, read from System Settings -> General -> Sharing.
enum HostLocalNames {
    static func computerName() -> String {
        guard var name = Host.current().localizedName, !name.isEmpty else { return "Mac" }

        // PairingCard allows at most 128 UTF-8 bytes.
        while name.utf8.count > 128 { name.removeLast() }
        return name
    }

    static func localNetworkHost() -> String {
        if let name = SCDynamicStoreCopyLocalHostName(nil) as String?, !name.isEmpty {
            return name + ".local"
        }

        let hostName = ProcessInfo.processInfo.hostName
        return hostName.isEmpty ? "localhost" : hostName
    }
}
