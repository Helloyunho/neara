//
//  DisplayModeTest.swift
//  neara
//
//  Created by Helloyunho on 12/3/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct DisplayModeTest {
    enum TestError: Error {
        case failed(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        func check(
            _ condition: Bool,
            _ description: String
        ) throws {
            guard condition else {
                throw TestError.failed(description)
            }

            print("[DisplayMode] PASS:", description)
        }

        // MARK: - Scale calculations

        let retina = try DisplayModeCalculator.mode(
            pointWidth: 1376,
            pointHeight: 988,
            scale: .retina1x
        )
        try check(
            retina
                == DisplayMode(
                    pixelWidth: 2752,
                    pixelHeight: 1976,
                    hiDPI: true,
                    scale: .retina1x
                ) && retina.logicalWidth == 1376 && retina.logicalHeight == 988,
            "retina2x(1376, 988) -> 2752x1976 hiDPI true"
        )

        let standard = try DisplayModeCalculator.mode(
            pointWidth: 1376,
            pointHeight: 988,
            scale: .standard1x
        )
        try check(
            standard
                == DisplayMode(
                    pixelWidth: 1376,
                    pixelHeight: 988,
                    hiDPI: false,
                    scale: .standard1x
                ),
            "standard1x(1376, 988) -> 1376x988 hiDPI false"
        )

        let half = try DisplayModeCalculator.mode(
            pointWidth: 1376,
            pointHeight: 988,
            scale: .half
        )
        try check(
            half
                == DisplayMode(
                    pixelWidth: 688,
                    pixelHeight: 494,
                    hiDPI: false,
                    scale: .half
                ),
            "half(1376, 988) -> 688x494 hiDPI false"
        )

        let moreSpace = try DisplayModeCalculator.mode(
            pointWidth: 1376,
            pointHeight: 988,
            scale: .moreSpace
        )
        try check(
            moreSpace
                == DisplayMode(
                    pixelWidth: 2752,
                    pixelHeight: 1976,
                    hiDPI: false,
                    scale: .moreSpace
                ) && moreSpace.logicalWidth == 2752 && moreSpace.logicalHeight == 1976,
            "moreSpace(1376, 988) -> 2752x1976 hiDPI false"
        )

        // MARK: - rotationSwapsDimensions

        let rotated = try DisplayModeCalculator.mode(
            pointWidth: 988,
            pointHeight: 1376,
            scale: .retina1x
        )
        try check(
            rotated
                == DisplayMode(
                    pixelWidth: 1976,
                    pixelHeight: 2752,
                    hiDPI: true,
                    scale: .retina1x
                ),
            "rotationSwapsDimensions: retina2x(988, 1376) -> 1976x2752"
        )

        // MARK: - Odd dimension rounding down to even

        let oddHalf = try DisplayModeCalculator.mode(
            pointWidth: 1375,
            pointHeight: 989,
            scale: .half
        )
        try check(
            oddHalf
                == DisplayMode(
                    pixelWidth: 686,
                    pixelHeight: 494,
                    hiDPI: false,
                    scale: .half
                ),
            "Odd rounding: half(1375, 989) -> 686x494"
        )

        // MARK: - Over maximum pixel dimension & fallback

        do {
            _ = try DisplayModeCalculator.mode(
                pointWidth: 2100,
                pointHeight: 1000,
                scale: .retina1x
            )
            throw TestError.failed(
                "retina2x(2100, 1000) should exceed max"
            )
        } catch DisplayModeError.exceedsMaximumPixelDimension {
            try check(
                true,
                "Over max: retina2x(2100, 1000) throws"
            )
        }

        let fallbackMode = try DisplayModeCalculator.bestMode(
            pointWidth: 2100,
            pointHeight: 1000,
            requested: .retina1x
        )
        try check(
            fallbackMode
                == DisplayMode(
                    pixelWidth: 3150,
                    pixelHeight: 1500,
                    hiDPI: false,
                    scale: .standard1_5x
                ),
            "bestMode(2100, 1000, requested: .retina1x) -> standard1_5x 3150x1500"
        )

        // MARK: - Below minimum point dimension

        do {
            _ = try DisplayModeCalculator.mode(
                pointWidth: 200,
                pointHeight: 900,
                scale: .standard1x
            )
            throw TestError.failed(
                "standard1x(200, 900) should fail minimum point check"
            )
        } catch DisplayModeError.belowMinimumPointDimension {
            try check(
                true,
                "Below min: standard1x(200, 900) throws"
            )
        }

        // MARK: - Scale fallback chain

        try check(
            DisplayScale.retina1_5x.fallback == .moreSpace
                && DisplayScale.moreSpace.fallback == .retina1x
                && DisplayScale.retina1x.fallback == .standard1_5x
                && DisplayScale.standard1_5x.fallback == .standard1x
                && DisplayScale.standard1x.fallback == .half
                && DisplayScale.half.fallback == nil,
            "DisplayScale fallback chain: retina1_5x -> moreSpace -> retina1x -> standard1_5x -> standard1x -> half -> nil"
        )

        // MARK: - Frame rate fallback and keyframe interval

        try check(
            FrameRatePreference.fps120.fallback == .fps60
                && FrameRatePreference.fps60.fallback == .fps30
                && FrameRatePreference.fps30.fallback == nil
                && FrameRatePreference.fps120.keyframeInterval == 120
                && FrameRatePreference.fps60.keyframeInterval == 60
                && FrameRatePreference.fps30.keyframeInterval == 30,
            "FrameRatePreference fallback (120 -> 60 -> 30 -> nil) and keyframeInterval"
        )

        print("[DisplayMode] ALL CHECKS PASSED")
    }
}
