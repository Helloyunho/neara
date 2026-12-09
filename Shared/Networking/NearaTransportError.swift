//
//  NearaTransportError.swift
//  neara
//
//  Created by Helloyunho on 12/1/26.
//

import Foundation

enum TrustedConnectionState: Equatable {
    case disconnected
    case listening
    case connecting
    case authenticating
    case verifyingTrust
    case connected
    case failed(String)
}

enum NearaTransportError: Error, Equatable, Sendable {
    case alreadyRunning
    case invalidPort

    static func versionMismatchMessage(
        peerVersion: UInt8, localVersion: UInt8 = StreamMessage.protocolVersion,
        localRole: DeviceRole
    ) -> String {
        switch localRole {
        case .client:
            return String(
                localized:
                    "This Mac runs a different version of neara (protocol v\(Int(peerVersion)), this device v\(Int(localVersion))). Update both apps.",
                comment: "Protocol version mismatch. The arguments are the protocol versions of the Mac and this device.")

        case .host:
            return String(
                localized:
                    "This device runs a different version of neara (protocol v\(Int(peerVersion)), this Mac v\(Int(localVersion))). Update both apps.",
                comment: "Protocol version mismatch. The arguments are the protocol versions of the device and this Mac.")
        }
    }
}
