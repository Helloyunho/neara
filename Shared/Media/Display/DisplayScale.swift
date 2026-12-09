//
//  DisplayScale.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

enum DisplayScale: String, Codable, CaseIterable, Sendable {
    case moreSpace
    case retina1_5x
    case standard1_5x
    case retina1x
    case standard1x
    case half

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)

        guard let value = Self(rawValue: rawValue) else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unknown DisplayScale: \(rawValue)")
        }

        self = value
    }
}

enum FrameRatePreference: Int, Codable, CaseIterable, Sendable {
    case fps30 = 30
    case fps60 = 60
    case fps120 = 120
}

struct DisplayMode: Codable, Equatable, Sendable {
    let pixelWidth: UInt32
    let pixelHeight: UInt32
    let hiDPI: Bool
    let scale: DisplayScale
}

enum BitratePreference: Codable, Equatable, Sendable {
    case auto
    case fixed(megabitsPerSecond: Int)

    static let fixedChoices = [10, 20, 35, 50]
}
