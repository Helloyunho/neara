//
//  CanvasLetterboxTest.swift
//  neara
//
//  Created by Helloyunho on 12/20/26.
//

import CoreGraphics
import Foundation
import Testing

@testable import neara_Server

@Suite struct CanvasLetterboxTest {
    @Test func matchingShapesHaveNoBars() {
        let box = CanvasLetterbox(
            display: CGSize(width: 1600, height: 1000), canvas: CGSize(width: 800, height: 500))

        #expect(box.content == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test func widerDisplayGetsBarsAboveAndBelow() {
        let box = CanvasLetterbox(
            display: CGSize(width: 1600, height: 900), canvas: CGSize(width: 800, height: 800))

        #expect(box.content.minX == 0 && box.content.width == 1)
        #expect(abs(box.content.height - 0.5625) < 1e-9)
        #expect(abs(box.content.minY - 0.21875) < 1e-9)
    }

    @Test func tallerCanvasPixelRectIsCentered() {
        let box = CanvasLetterbox(
            display: CGSize(width: 1600, height: 1000), canvas: CGSize(width: 1000, height: 1600))
        let rect = box.pixelRect(in: CGSize(width: 1000, height: 1600))

        #expect(rect == CGRect(x: 0, y: 487, width: 1000, height: 626))
    }

    @Test func touchesMapOntoTheDisplay() {
        let box = CanvasLetterbox(
            display: CGSize(width: 1600, height: 900), canvas: CGSize(width: 800, height: 800))
        let maximum = TouchInput.maxCoordinate

        let center = box.displayCoordinate(x: maximum / 2, y: maximum / 2)
        #expect(abs(Int(center.x) - Int(maximum / 2)) <= 1)
        #expect(abs(Int(center.y) - Int(maximum / 2)) <= 1)

        // Inside the top bar clamps to the top edge, the same on the bottom.
        #expect(box.displayCoordinate(x: 100, y: 0).y == 0)
        #expect(box.displayCoordinate(x: 100, y: maximum).y == maximum)

        // The picture's own top-left corner is the display's.
        let corner = box.displayCoordinate(
            x: 0, y: UInt16((box.content.minY * Double(maximum)).rounded()))
        #expect(corner.x == 0 && corner.y <= 1)
    }

    @Test func canvasBoundsCoverTheBars() {
        let box = CanvasLetterbox(
            display: CGSize(width: 1600, height: 900), canvas: CGSize(width: 800, height: 800))
        let display = CGRect(x: 100, y: 50, width: 1600, height: 900)
        let bounds = box.canvasBounds(forDisplay: display)

        // The video's middle lands in the middle of the display.
        #expect(abs((bounds.minX + bounds.width / 2) - display.midX) < 1e-6)
        #expect(abs((bounds.minY + bounds.height / 2) - display.midY) < 1e-6)

        // A touch at the picture's top edge is the display's top edge.
        let topEdge = bounds.minY + box.content.minY * bounds.height
        #expect(abs(topEdge - display.minY) < 1e-6)
    }

    @Test func changedScreenNeedsANewSession() {
        let mode = DisplayMode(pixelWidth: 2000, pixelHeight: 1000, hiDPI: false, scale: .retina1x)
        let screens = [
            MirrorDisplay(id: 1, name: "Built-in", isMain: true),
            MirrorDisplay(id: 2, name: "External", isMain: false),
        ]
        let mirroring = DisplayConfigurationApplied(
            mode: mode, frameRate: .fps60, maximumBitRate: 1, source: .mirror,
            mirroredDisplayID: 1, mirrorDisplays: screens)
        var preferences = DevicePreferences.default

        preferences.displaySource = .mirror
        #expect(!mirroring.showsDifferentScreen(than: preferences))

        preferences.mirrorDisplayID = 2
        #expect(mirroring.showsDifferentScreen(than: preferences))

        // A screen that has gone away falls back to the main one, so nothing to redo.
        preferences.mirrorDisplayID = 9
        #expect(!mirroring.showsDifferentScreen(than: preferences))

        preferences.displaySource = .extended
        #expect(mirroring.showsDifferentScreen(than: preferences))
    }

    @Test func displayRotationPreRotatesPanelCoordinates() {
        let max = TouchInput.maxCoordinate
        let x: UInt16 = 4000
        let y: UInt16 = 12000

        #expect(DisplayRotation(degrees: 0) == .degrees0)
        #expect(DisplayRotation(degrees: 90) == .degrees90)
        #expect(DisplayRotation(degrees: 180) == .degrees180)
        #expect(DisplayRotation(degrees: 270) == .degrees270)
        #expect(DisplayRotation(degrees: -90) == .degrees270)
        #expect(DisplayRotation(degrees: 360) == .degrees0)

        #expect(DisplayRotation.degrees0.panelCoordinate(x: x, y: y) == (x, y))
        // 90 deg CW: visual top-left (0, 0) sits at physical bottom-left (0, max).
        #expect(DisplayRotation.degrees90.panelCoordinate(x: 0, y: 0) == (0, max))
        #expect(DisplayRotation.degrees90.panelCoordinate(x: x, y: y) == (y, max - x))
        // 180 deg: both axes flip.
        #expect(DisplayRotation.degrees180.panelCoordinate(x: x, y: y) == (max - x, max - y))
        // 270 deg CW: visual top-left (0, 0) sits at physical top-right (max, 0).
        #expect(DisplayRotation.degrees270.panelCoordinate(x: 0, y: 0) == (max, 0))
        #expect(DisplayRotation.degrees270.panelCoordinate(x: x, y: y) == (max - y, x))
    }
}
