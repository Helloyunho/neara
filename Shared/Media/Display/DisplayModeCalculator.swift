//
//  DisplayModeCalculator.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//

import Foundation

extension DisplayScale {
    var fallback: DisplayScale? {
        switch self {
        case .moreSpace: return .retina1x
        case .retina1x: return .standard1_5x
        case .standard1x: return .half
        case .half: return nil
        case .retina1_5x: return .moreSpace
        case .standard1_5x: return .standard1x
        }
    }
}

extension FrameRatePreference {
    var fallback: FrameRatePreference? {
        switch self {
        case .fps120: return .fps60
        case .fps60: return .fps30
        case .fps30: return nil
        }
    }

    var keyframeInterval: Int { rawValue }
}

extension DisplayMode {
    var logicalWidth: UInt32 { hiDPI ? pixelWidth / 2 : pixelWidth }

    var logicalHeight: UInt32 { hiDPI ? pixelHeight / 2 : pixelHeight }
}

enum DisplayModeError: Error, Equatable, Sendable {
    case belowMinimumPointDimension
    case exceedsMaximumPixelDimension
}

enum DisplayModeCalculator {
    // MARK: - Properties

    static let maximumPixelDimension: UInt32 = 4096
    static let minimumPointDimension: UInt16 = 320

    // MARK: - Methods

    static func mode(pointWidth: UInt16, pointHeight: UInt16, scale: DisplayScale) throws
        -> DisplayMode
    {
        guard pointWidth >= minimumPointDimension, pointHeight >= minimumPointDimension else {
            throw DisplayModeError.belowMinimumPointDimension
        }

        let rawWidth: UInt32
        let rawHeight: UInt32
        let hiDPI: Bool

        switch scale {
        case .retina1x:
            rawWidth = UInt32(pointWidth) * 2
            rawHeight = UInt32(pointHeight) * 2
            hiDPI = true
        case .standard1x:
            rawWidth = UInt32(pointWidth)
            rawHeight = UInt32(pointHeight)
            hiDPI = false
        case .half:
            rawWidth = UInt32(pointWidth) / 2
            rawHeight = UInt32(pointHeight) / 2
            hiDPI = false
        case .moreSpace:
            rawWidth = UInt32(pointWidth) * 2
            rawHeight = UInt32(pointHeight) * 2
            hiDPI = false
        case .retina1_5x:
            rawWidth = UInt32(pointWidth) * 3
            rawHeight = UInt32(pointHeight) * 3
            hiDPI = true
        case .standard1_5x:
            rawWidth = UInt32(Double(pointWidth) * 1.5)
            rawHeight = UInt32(Double(pointHeight) * 1.5)
            hiDPI = false
        }

        let pixelWidth = rawWidth & ~UInt32(1)
        let pixelHeight = rawHeight & ~UInt32(1)

        guard pixelWidth > 0, pixelHeight > 0, pixelWidth <= maximumPixelDimension,
            pixelHeight <= maximumPixelDimension
        else { throw DisplayModeError.exceedsMaximumPixelDimension }

        return DisplayMode(
            pixelWidth: pixelWidth, pixelHeight: pixelHeight, hiDPI: hiDPI, scale: scale)
    }

    static func bestMode(pointWidth: UInt16, pointHeight: UInt16, requested: DisplayScale) throws
        -> DisplayMode
    {
        var current: DisplayScale? = requested

        while let scale = current {
            do {
                return try mode(pointWidth: pointWidth, pointHeight: pointHeight, scale: scale)
            } catch DisplayModeError.belowMinimumPointDimension {
                throw DisplayModeError.belowMinimumPointDimension
            } catch DisplayModeError.exceedsMaximumPixelDimension { current = scale.fallback }
        }

        throw DisplayModeError.exceedsMaximumPixelDimension
    }
}
