//
//  MicrophoneDriverProtocol.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation

/// Where the "neara Microphone" Audio Server plug-in lives and how to find
/// its devices. The plug-in is a loopback: audio played to the hidden feed
/// device comes out of the visible microphone.
nonisolated enum MicrophoneDriverProtocol {
    /// The hidden output-only device the app plays into. Matches the feed
    /// device's `DeviceUID` in `MicrophoneDriver.cpp`.
    static let feedDeviceUID = "neara-microphone-feed"

    /// The plug-in's file name; the build setting `PRODUCT_NAME` plus `.driver`.
    static let bundleName = "neara Microphone.driver"

    static let installDirectory = URL(
        fileURLWithPath: "/Library/Audio/Plug-Ins/HAL", isDirectory: true)

    static var installedURL: URL { installDirectory.appendingPathComponent(bundleName) }

    /// The copy shipped inside this app, which "Install driver" installs.
    static var embeddedURL: URL? {
        Bundle.main.builtInPlugInsURL?.appendingPathComponent(bundleName)
    }
}
