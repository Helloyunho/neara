//
//  SessionDisplay.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import ColorSync
import CoreGraphics
import CoreHID
import Foundation
import os

/// What a session captures and points its touches at: a virtual display made
/// for the iPad, or the Mac's own main display.
@MainActor final class SessionDisplay {
    // MARK: - Private Methods

    /// Applies `mode` and `frameRate` to a `CGVirtualDisplay`.
    /// For HiDPI modes (`mode.hiDPI == true`), `CGVirtualDisplayMode`
    /// takes the logical size (`pixelWidth / 2 x pixelHeight / 2`)
    /// with `settings.hiDPI = 1` so macOS synthesizes a 2x backing
    /// store up to `maxPixelsWide`/`maxPixelsHigh`.
    private static func applySettings(
        to display: CGVirtualDisplay, mode: DisplayMode, frameRate: FrameRatePreference
    ) throws {
        let modeWidth = mode.logicalWidth
        let modeHeight = mode.logicalHeight

        // Offer the pixel-size mode too: with hiDPI = 1 macOS derives
        // its 2x "looks like" modes from the pixel-size entry, so the
        // exact HiDPI mode (logical size on a 2x backing) only exists
        // when both are listed.
        var sizes = [(UInt32(mode.pixelWidth), UInt32(mode.pixelHeight))]
        if modeWidth != mode.pixelWidth || modeHeight != mode.pixelHeight {
            sizes.append((UInt32(modeWidth), UInt32(modeHeight)))
        }

        let cgModes = sizes.compactMap {
            CGVirtualDisplayMode(width: $0.0, height: $0.1, refreshRate: Double(frameRate.rawValue))
        }

        guard cgModes.count == sizes.count else {
            NearaLog.display.error("Mode creation failed")
            throw HostSessionError.displayModeCreationFailed
        }

        let settings = CGVirtualDisplaySettings()

        settings.hiDPI = mode.hiDPI ? 1 : 0
        settings.rotation = 0
        settings.modes = cgModes

        guard display.apply(settings) else {
            NearaLog.display.error("Settings rejected")
            throw HostSessionError.displaySettingsRejected
        }

        NearaLog.display.info(
            "Applied \(modeWidth, privacy: .public)x\(modeHeight, privacy: .public) (pixels \(mode.pixelWidth, privacy: .public)x\(mode.pixelHeight, privacy: .public)) hiDPI \(mode.hiDPI, privacy: .public) @\(frameRate.rawValue, privacy: .public)"
        )
    }

    /// A touchscreen that macOS ties to `displayID`, so touches land on it.
    private static func makeTouchDevice(displayID: CGDirectDisplayID) async throws -> (
        HIDVirtualDevice?, TouchscreenDelegate
    ) {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID) else {
            NearaLog.display.error("UUID unavailable")
            throw HostSessionError.displayUUIDUnavailable
        }

        let displayUUID = CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String

        NearaLog.display.info("Display UUID: \(displayUUID, privacy: .public)")

        let delegate = TouchscreenDelegate()
        let device = HIDVirtualDevice(
            properties: .init(
                descriptor: TouchscreenDescriptor.hidDescriptor, vendorID: 0x1337,
                productID: 0x0001, product: "Neara Touchscreen", manufacturer: "Neara",
                extraProperties: ["displayUUID": displayUUID as NSString]))

        await device?.activate(delegate: delegate)

        return (device, delegate)
    }

    // MARK: - Properties

    /// Only an extended session owns a virtual display.
    let display: CGVirtualDisplay?
    let displayID: CGDirectDisplayID
    let source: DisplaySource

    let touchDevice: HIDVirtualDevice?
    let delegate: TouchscreenDelegate

    let generation: UUID

    private(set) var mode: DisplayMode
    private(set) var frameRate: FrameRatePreference

    // MARK: - Initialization

    init(
        display: CGVirtualDisplay?, displayID: CGDirectDisplayID, source: DisplaySource,
        touchDevice: HIDVirtualDevice?, delegate: TouchscreenDelegate, generation: UUID = UUID(),
        mode: DisplayMode, frameRate: FrameRatePreference = .fps60
    ) {
        self.display = display
        self.displayID = displayID
        self.source = source
        self.touchDevice = touchDevice
        self.delegate = delegate
        self.generation = generation
        self.mode = mode
        self.frameRate = frameRate
    }

    // MARK: - Methods

    /// macOS picks its own mode after settings change (after a
    /// rotation it chose the smallest, and it never chose the 2x
    /// backing). Select the exact logical/pixel mode explicitly,
    /// retrying while the new mode list is published.
    static func selectMode(displayID: CGDirectDisplayID, mode: DisplayMode) async {
        let logicalWidth = Int(mode.logicalWidth)
        let logicalHeight = Int(mode.logicalHeight)
        let pixelWidth = Int(mode.pixelWidth)
        let pixelHeight = Int(mode.pixelHeight)

        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary

        var available: [CGDisplayMode] = []

        for _ in 0..<20 {
            available = (CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode]) ?? []

            if let match = available.first(where: {
                $0.width == logicalWidth && $0.height == logicalHeight
                    && $0.pixelWidth == pixelWidth && $0.pixelHeight == pixelHeight
            }) {
                if let current = CGDisplayCopyDisplayMode(displayID), current.width == logicalWidth,
                    current.pixelWidth == pixelWidth, current.height == logicalHeight,
                    current.pixelHeight == pixelHeight
                {
                    NearaLog.display.debug("Mode already selected")
                    return
                }

                var config: CGDisplayConfigRef?
                guard CGBeginDisplayConfiguration(&config) == .success else { break }

                CGConfigureDisplayWithDisplayMode(config, displayID, match, nil)

                let result = CGCompleteDisplayConfiguration(config, .forSession)

                NearaLog.display.info(
                    "Selected \(logicalWidth, privacy: .public)x\(logicalHeight, privacy: .public) on \(pixelWidth, privacy: .public)x\(pixelHeight, privacy: .public): \(result == .success ? "ok" : "error \(result.rawValue)", privacy: .public)"
                )
                return
            }

            try? await Task.sleep(for: .milliseconds(100))
        }

        let availableModes = available.map {
            "\($0.width)x\($0.height)@\($0.pixelWidth)x\($0.pixelHeight)"
        }.joined(separator: " ")
        NearaLog.display.warning(
            "Wanted \(logicalWidth, privacy: .public)x\(logicalHeight, privacy: .public) on \(pixelWidth, privacy: .public)x\(pixelHeight, privacy: .public); available: \(availableModes, privacy: .public)"
        )
    }

    /// `serial` should come from `VirtualDisplaySerial.forDevice` for a
    /// display that belongs to an iPad, so macOS remembers where it goes;
    /// nil takes a fresh one.
    static func create(
        name: String = "neara", serial: UInt32? = nil, mode: DisplayMode,
        frameRate: FrameRatePreference = .fps60
    ) async throws -> SessionDisplay {
        let serial = serial ?? VirtualDisplaySerial.nextUnassigned()

        let displayDescriptor = CGVirtualDisplayDescriptor()

        displayDescriptor.name = name
        displayDescriptor.vendorID = 0x1337
        displayDescriptor.productID = 0x0001
        displayDescriptor.serialNum = serial
        displayDescriptor.serialNumber = serial

        displayDescriptor.maxPixelsWide = max(
            DisplayModeCalculator.maximumPixelDimension, mode.pixelWidth)
        displayDescriptor.maxPixelsHigh = max(
            DisplayModeCalculator.maximumPixelDimension, mode.pixelHeight)

        displayDescriptor.sizeInMillimeters = CGSize(width: 528, height: 297)

        displayDescriptor.queue = DispatchQueue.global(qos: .userInitiated)

        displayDescriptor.redPrimary = CGPoint(x: 0.64, y: 0.33)
        displayDescriptor.greenPrimary = CGPoint(x: 0.30, y: 0.60)
        displayDescriptor.bluePrimary = CGPoint(x: 0.15, y: 0.06)
        displayDescriptor.whitePoint = CGPoint(x: 0.3127, y: 0.3290)

        guard let display = CGVirtualDisplay(descriptor: displayDescriptor) else {
            NearaLog.display.error("Creation failed")
            throw HostSessionError.displayCreationFailed
        }

        try applySettings(to: display, mode: mode, frameRate: frameRate)

        try await Task.sleep(for: .seconds(1))

        await selectMode(displayID: display.displayID, mode: mode)

        let (touchDevice, delegate) = try await Self.makeTouchDevice(displayID: display.displayID)

        return SessionDisplay(
            display: display, displayID: display.displayID, source: .extended,
            touchDevice: touchDevice, delegate: delegate, mode: mode, frameRate: frameRate)
    }

    /// The Mac's main display, left exactly as it is. `mode` only sizes the
    /// picture that is sent; it doesn't change the screen.
    static func createMirror(
        displayID requested: UInt32?, mode: DisplayMode, frameRate: FrameRatePreference
    ) async throws -> SessionDisplay {
        let displayID =
            mirrorableDisplays().contains(where: { $0.id == requested })
            ? requested ?? CGMainDisplayID() : CGMainDisplayID()
        let (touchDevice, delegate) = try await makeTouchDevice(displayID: displayID)

        return SessionDisplay(
            display: nil, displayID: displayID, source: .mirror, touchDevice: touchDevice,
            delegate: delegate, mode: mode, frameRate: frameRate)
    }

    /// The Mac's screens a session can mirror: not the virtual ones neara makes for iPads.
    static func mirrorableDisplays() -> [MirrorDisplay] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }

        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }

        let names = Dictionary(
            NSScreen.screens.compactMap { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                    .map { ($0.uint32Value, screen.localizedName) }
            }, uniquingKeysWith: { first, _ in first })

        return ids.prefix(Int(count)).filter { CGDisplayVendorNumber($0) != 0x1337 }
            .prefix(MirrorDisplay.maximumCount).map {
                MirrorDisplay(
                    id: $0, name: names[$0] ?? "Display", isMain: CGDisplayIsMain($0) != 0)
            }
    }

    func apply(mode: DisplayMode, frameRate: FrameRatePreference = .fps60) async throws {
        if let display {
            try Self.applySettings(to: display, mode: mode, frameRate: frameRate)

            await Self.selectMode(displayID: display.displayID, mode: mode)
        }

        self.mode = mode
        self.frameRate = frameRate
    }
}
