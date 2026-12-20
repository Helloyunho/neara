//
//  DisplayPrivacyCurtain.swift
//  neara Server
//
//  Created by Helloyunho on 12/20/26.
//

import CoreGraphics
import Darwin
import Foundation
import os

/// Dims a mirrored Mac display for privacy while ScreenCaptureKit continues
/// capturing the full framebuffer, and restores it cleanly when turned off,
/// when the session ends, or when the app exits.
@MainActor final class DisplayPrivacyCurtain {
    // MARK: - Private Types

    private typealias GetBrightnessFn =
        @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>)
        -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private enum DisplayServices {
        private static let handle: UnsafeMutableRawPointer? = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
            RTLD_LAZY)

        static let getBrightness: GetBrightnessFn? = {
            guard let handle, let sym = dlsym(handle, "DisplayServicesGetBrightness") else {
                return nil
            }
            return unsafeBitCast(sym, to: GetBrightnessFn.self)
        }()

        static let setBrightness: SetBrightnessFn? = {
            guard let handle, let sym = dlsym(handle, "DisplayServicesSetBrightness") else {
                return nil
            }
            return unsafeBitCast(sym, to: SetBrightnessFn.self)
        }()
    }

    // MARK: - Private Properties

    private var dimmedDisplayID: CGDirectDisplayID?
    private var savedBrightness: Float?

    // MARK: - Properties

    var isActive: Bool { dimmedDisplayID != nil }

    // MARK: - Initialization

    isolated deinit { restore() }

    // MARK: - Methods

    func apply(displayID: CGDirectDisplayID?) {
        guard displayID != dimmedDisplayID else { return }

        restore()

        guard let displayID else { return }

        if let getBrightness = DisplayServices.getBrightness,
            let setBrightness = DisplayServices.setBrightness
        {
            var current: Float = 0
            if getBrightness(displayID, &current) == 0 {
                savedBrightness = current
                _ = setBrightness(displayID, 0)
            }
        }

        let zeroTable: [CGGammaValue] = [0, 0]
        let gammaResult = CGSetDisplayTransferByTable(
            displayID, 2, zeroTable, zeroTable, zeroTable)

        dimmedDisplayID = displayID
        NearaLog.display.info(
            "Privacy curtain enabled for display \(displayID, privacy: .public) (gamma=\(gammaResult.rawValue, privacy: .public))"
        )
    }

    func restore() {
        guard let displayID = dimmedDisplayID else { return }

        dimmedDisplayID = nil
        CGDisplayRestoreColorSyncSettings()

        if let previous = savedBrightness, let setBrightness = DisplayServices.setBrightness {
            _ = setBrightness(displayID, previous)
        }
        savedBrightness = nil

        NearaLog.display.info("Privacy curtain restored for display \(displayID, privacy: .public)")
    }
}
