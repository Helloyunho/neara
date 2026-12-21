//
//  DisplayDimmer.swift
//  neara Server
//
//  Created by Helloyunho on 12/22/26.
//

import ColorSync
import CoreGraphics
import Darwin
import Foundation
import os

struct DisplayGammaTable: Equatable {
    var red: [CGGammaValue]
    var green: [CGGammaValue]
    var blue: [CGGammaValue]

    static let black = Self(red: [0, 0], green: [0, 0], blue: [0, 0])

    var isBlack: Bool { (red + green + blue).allSatisfy { $0 == 0 } }
}

@MainActor protocol DisplayDimmingHardware {
    func isOnline(_ displayID: CGDirectDisplayID) -> Bool
    func uuid(for displayID: CGDirectDisplayID) -> String?
    func displayID(forUUID uuid: String) -> CGDirectDisplayID?

    /// Nil when the display's backlight can't be controlled.
    func brightness(of displayID: CGDirectDisplayID) -> Float?
    @discardableResult func setBrightness(_ brightness: Float, of displayID: CGDirectDisplayID)
        -> Bool

    func gamma(of displayID: CGDirectDisplayID) -> DisplayGammaTable?
    @discardableResult func setGamma(_ gamma: DisplayGammaTable, of displayID: CGDirectDisplayID)
        -> Bool

    /// Puts back the colors of every display at once.
    func resetGamma()
}

/// Blacks out displays while ScreenCaptureKit keeps capturing them. Sessions
/// share it, so a display stays dark until the last one lets go of it.
@MainActor final class DisplayDimmer {
    // MARK: - Private Types

    private struct DimmedDisplay {
        var owners: Set<UUID>
        let uuid: String?
        let gamma: DisplayGammaTable?
    }

    // MARK: - Private Properties

    private static let savedBrightnessKey = "neara.dimmedDisplayBrightness"

    private let hardware: any DisplayDimmingHardware
    private let defaults: UserDefaults
    private var dimmed: [CGDirectDisplayID: DimmedDisplay] = [:]

    /// Original brightness by display UUID. macOS undoes the colors when neara
    /// quits or crashes but not the brightness, so it is kept on disk.
    private var savedBrightness: [String: Float] {
        get { defaults.dictionary(forKey: Self.savedBrightnessKey) as? [String: Float] ?? [:] }
        set { defaults.set(newValue, forKey: Self.savedBrightnessKey) }
    }

    // MARK: - Properties

    static let shared = DisplayDimmer()

    // MARK: - Initialization

    init(
        hardware: (any DisplayDimmingHardware)? = nil, defaults: UserDefaults = .standard
    ) {
        self.hardware = hardware ?? SystemDisplayDimmingHardware()
        self.defaults = defaults
    }

    // MARK: - Private Methods

    private func blackOut(_ displayID: CGDirectDisplayID, uuid: String?) -> Bool {
        guard hardware.setGamma(.black, of: displayID) else { return false }

        if let uuid, let brightness = hardware.brightness(of: displayID) {
            // One left from a crash is the real original.
            if savedBrightness[uuid] == nil { savedBrightness[uuid] = brightness }

            hardware.setBrightness(0, of: displayID)
        }

        return true
    }

    private func restore(_ displayID: CGDirectDisplayID) {
        guard let display = dimmed.removeValue(forKey: displayID) else { return }

        if dimmed.isEmpty {
            hardware.resetGamma()
        } else if let gamma = display.gamma {
            hardware.setGamma(gamma, of: displayID)
        }

        restoreLeftoverBrightness()

        NearaLog.display.info("Display \(displayID, privacy: .public) no longer dimmed")
    }

    // MARK: - Methods

    func isDimmed(_ displayID: CGDirectDisplayID) -> Bool { dimmed[displayID] != nil }

    /// Returns whether the display is dark.
    @discardableResult func dim(_ displayID: CGDirectDisplayID, for owner: UUID) -> Bool {
        if dimmed[displayID] != nil {
            dimmed[displayID]?.owners.insert(owner)
            return true
        }

        let uuid = hardware.uuid(for: displayID)
        let gamma = hardware.gamma(of: displayID)

        guard blackOut(displayID, uuid: uuid) else {
            NearaLog.display.error("Display \(displayID, privacy: .public) can't be dimmed")
            return false
        }

        dimmed[displayID] = DimmedDisplay(owners: [owner], uuid: uuid, gamma: gamma)

        NearaLog.display.info("Display \(displayID, privacy: .public) dimmed")

        return true
    }

    func release(_ displayID: CGDirectDisplayID, for owner: UUID) {
        dimmed[displayID]?.owners.remove(owner)

        if dimmed[displayID]?.owners.isEmpty == true { restore(displayID) }
    }

    func releaseAll() { for displayID in Array(dimmed.keys) { restore(displayID) } }

    /// Darkens displays again after macOS put their colors back, which it does
    /// when displays wake or change.
    func refresh() {
        for (displayID, display) in dimmed where hardware.isOnline(displayID) {
            guard hardware.gamma(of: displayID)?.isBlack != true else { continue }

            if !blackOut(displayID, uuid: display.uuid) { restore(displayID) }
        }

        restoreLeftoverBrightness()
    }

    /// Brings back the brightness of displays nobody is dimming, such as after
    /// a crash. One that is unplugged keeps its value until it returns.
    func restoreLeftoverBrightness() {
        let inUse = Set(dimmed.values.compactMap(\.uuid))

        for (uuid, brightness) in savedBrightness where !inUse.contains(uuid) {
            guard let displayID = hardware.displayID(forUUID: uuid),
                hardware.setBrightness(brightness, of: displayID)
            else { continue }

            savedBrightness[uuid] = nil
        }
    }
}

struct SystemDisplayDimmingHardware: DisplayDimmingHardware {
    // MARK: - Private Types

    private enum DisplayServices {
        typealias GetBrightness =
            @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

        private static let handle = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
            RTLD_LAZY)

        static let getBrightness = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
            .map { unsafeBitCast($0, to: GetBrightness.self) }

        static let setBrightness = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
            .map { unsafeBitCast($0, to: SetBrightness.self) }
    }

    // MARK: - Methods

    func isOnline(_ displayID: CGDirectDisplayID) -> Bool { CGDisplayIsOnline(displayID) != 0 }

    func uuid(for displayID: CGDirectDisplayID) -> String? {
        CGDisplayCreateUUIDFromDisplayID(displayID).map {
            CFUUIDCreateString(nil, $0.takeRetainedValue()) as String
        }
    }

    func displayID(forUUID uuid: String) -> CGDirectDisplayID? {
        guard let uuid = CFUUIDCreateFromString(nil, uuid as CFString) else { return nil }

        let displayID = CGDisplayGetDisplayIDFromUUID(uuid)

        return displayID != kCGNullDirectDisplay && isOnline(displayID) ? displayID : nil
    }

    func brightness(of displayID: CGDirectDisplayID) -> Float? {
        var brightness: Float = 0

        return DisplayServices.getBrightness?(displayID, &brightness) == 0 ? brightness : nil
    }

    func setBrightness(_ brightness: Float, of displayID: CGDirectDisplayID) -> Bool {
        DisplayServices.setBrightness?(displayID, brightness) == 0
    }

    func gamma(of displayID: CGDirectDisplayID) -> DisplayGammaTable? {
        let capacity = CGDisplayGammaTableCapacity(displayID)
        var count: UInt32 = 0
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red
        var blue = red

        guard capacity > 0,
            CGGetDisplayTransferByTable(displayID, capacity, &red, &green, &blue, &count)
                == .success, count > 0
        else { return nil }

        let used = Int(count)

        return DisplayGammaTable(
            red: Array(red.prefix(used)), green: Array(green.prefix(used)),
            blue: Array(blue.prefix(used)))
    }

    func setGamma(_ gamma: DisplayGammaTable, of displayID: CGDirectDisplayID) -> Bool {
        CGSetDisplayTransferByTable(
            displayID, UInt32(gamma.red.count), gamma.red, gamma.green, gamma.blue) == .success
    }

    func resetGamma() { CGDisplayRestoreColorSyncSettings() }
}
