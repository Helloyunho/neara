//
//  NearaBuildInfo.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

struct NearaBuildInfo: Codable, Equatable, Sendable {
    // MARK: - Properties

    static let supportedFeatures: [String] = [
        "video", "touch", "keyboard", "fn", "mediaKeys", "audio", "stats", "permissionChange",
        "displayConfig", "macUnlock", "microphone", "gamepad",
    ]

    let appVersion: String
    let build: String
    let protocolVersion: UInt8
    let features: [String]

    var logDescription: String {
        let featureList = features.joined(separator: ", ")

        return "[Hello] Peer neara \(appVersion) (\(build)) "
            + "protocol \(protocolVersion) features: \(featureList)"
    }

    // MARK: - Initialization

    init(
        appVersion: String, build: String, protocolVersion: UInt8 = StreamMessage.protocolVersion,
        features: [String] = NearaBuildInfo.supportedFeatures
    ) {
        self.appVersion = appVersion
        self.build = build
        self.protocolVersion = protocolVersion
        self.features = features
    }

    // MARK: - Methods

    static func current(bundle: Bundle = .main) -> NearaBuildInfo {
        let appVersion =
            bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0"

        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

        return NearaBuildInfo(
            appVersion: appVersion, build: build, protocolVersion: StreamMessage.protocolVersion,
            features: supportedFeatures)
    }

    func supports(_ feature: String) -> Bool { features.contains(feature) }
}
