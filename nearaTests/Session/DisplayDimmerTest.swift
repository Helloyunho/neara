//
//  DisplayDimmerTest.swift
//  neara
//
//  Created by Helloyunho on 12/22/26.
//

import CoreGraphics
import Foundation
import Testing

@testable import neara_Server

@MainActor private final class FakeDisplays: DisplayDimmingHardware {
    static let normal = DisplayGammaTable(red: [0, 1], green: [0, 1], blue: [0, 1])

    var online: Set<CGDirectDisplayID> = [1, 2]
    var brightness: [CGDirectDisplayID: Float] = [1: 0.8, 2: 0.5]
    var gamma: [CGDirectDisplayID: DisplayGammaTable] = [1: normal, 2: normal]
    var refusesGamma = false

    func isOnline(_ displayID: CGDirectDisplayID) -> Bool { online.contains(displayID) }
    func uuid(for displayID: CGDirectDisplayID) -> String? { "display-\(displayID)" }

    func displayID(forUUID uuid: String) -> CGDirectDisplayID? {
        online.first { self.uuid(for: $0) == uuid }
    }

    func brightness(of displayID: CGDirectDisplayID) -> Float? { brightness[displayID] }

    func setBrightness(_ value: Float, of displayID: CGDirectDisplayID) -> Bool {
        guard isOnline(displayID) else { return false }

        brightness[displayID] = value
        return true
    }

    func gamma(of displayID: CGDirectDisplayID) -> DisplayGammaTable? { gamma[displayID] }

    func setGamma(_ value: DisplayGammaTable, of displayID: CGDirectDisplayID) -> Bool {
        guard !refusesGamma, isOnline(displayID) else { return false }

        gamma[displayID] = value
        return true
    }

    func resetGamma() { gamma = gamma.mapValues { _ in Self.normal } }
}

@MainActor @Suite struct DisplayDimmerTest {
    private let displays = FakeDisplays()
    private let defaults: UserDefaults
    private let dimmer: DisplayDimmer

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "neara.tests.\(UUID().uuidString)"))
        dimmer = DisplayDimmer(hardware: displays, defaults: defaults)
    }

    @Test func sharedDisplayStaysDarkUntilTheLastSessionLetsGo() {
        let first = DisplayPrivacyCurtain(dimmer: dimmer)
        let second = DisplayPrivacyCurtain(dimmer: dimmer)

        first.apply(displayID: 1)
        second.apply(displayID: 1)
        first.restore()

        #expect(!first.isActive && second.isActive)
        #expect(displays.brightness[1] == 0 && displays.gamma[1]?.isBlack == true)

        second.restore()

        #expect(displays.brightness[1] == 0.8 && displays.gamma[1] == FakeDisplays.normal)
    }

    @Test func restoringOneDisplayLeavesOthersDark() {
        let first = DisplayPrivacyCurtain(dimmer: dimmer)
        let second = DisplayPrivacyCurtain(dimmer: dimmer)

        first.apply(displayID: 1)
        second.apply(displayID: 2)
        first.restore()

        #expect(displays.brightness[1] == 0.8 && displays.gamma[1] == FakeDisplays.normal)
        #expect(displays.brightness[2] == 0 && displays.gamma[2]?.isBlack == true)

        second.restore()
    }

    @Test func brightnessComesBackAfterACrash() {
        dimmer.dim(1, for: UUID())
        #expect(displays.brightness[1] == 0)

        // A new launch knows only what was saved.
        DisplayDimmer(hardware: displays, defaults: defaults).restoreLeftoverBrightness()

        #expect(displays.brightness[1] == 0.8)
    }

    @Test func unpluggedDisplayGetsItsBrightnessWhenItReturns() {
        let owner = UUID()

        dimmer.dim(1, for: owner)
        displays.online.remove(1)
        dimmer.release(1, for: owner)
        #expect(displays.brightness[1] == 0)

        displays.online.insert(1)
        dimmer.refresh()
        #expect(displays.brightness[1] == 0.8)
    }

    @Test func refusedDimmingIsNotReportedAsDimmed() {
        let curtain = DisplayPrivacyCurtain(dimmer: dimmer)

        displays.refusesGamma = true
        curtain.apply(displayID: 1)

        #expect(!curtain.isActive)
        #expect(displays.brightness[1] == 0.8)
    }

    @Test func refreshDarkensADisplayMacOSReset() {
        let curtain = DisplayPrivacyCurtain(dimmer: dimmer)

        curtain.apply(displayID: 1)
        displays.resetGamma()
        displays.brightness[1] = 0.3
        dimmer.refresh()

        #expect(displays.gamma[1]?.isBlack == true && displays.brightness[1] == 0)

        // The original brightness wins over the one macOS picked meanwhile.
        curtain.restore()
        #expect(displays.brightness[1] == 0.8)
    }

    @Test func refreshNoticesWhenDimmingStopsWorking() {
        let curtain = DisplayPrivacyCurtain(dimmer: dimmer)

        curtain.apply(displayID: 1)
        displays.resetGamma()
        displays.refusesGamma = true
        dimmer.refresh()

        #expect(!curtain.isActive)
        #expect(displays.brightness[1] == 0.8)
    }
}
