//
//  DisplaySource.swift
//  neara
//
//  Created by Helloyunho on 12/20/26.
//

import CoreGraphics
import Foundation

/// What the iPad shows of the Mac.
nonisolated enum DisplaySource: String, Codable, Equatable, Sendable, CaseIterable {
    /// A display the Mac creates just for this iPad, sized to its screen.
    case extended

    /// The Mac's own main screen, as it is.
    case mirror
}

extension DisplayConfigurationApplied {
    /// Whether the Mac is showing something other than what `preferences` ask for.
    func showsDifferentScreen(than preferences: DevicePreferences) -> Bool {
        let current = source ?? .extended

        guard current == preferences.displaySource else { return true }

        guard current == .mirror, let requested = preferences.mirrorDisplayID,
            let list = mirrorDisplays, list.contains(where: { $0.id == requested })
        else { return false }

        return requested != mirroredDisplayID
    }
}

/// One of the Mac's screens that can be mirrored.
nonisolated struct MirrorDisplay: Codable, Equatable, Sendable, Identifiable {
    static let maximumCount = 8
    static let maximumNameLength = 24

    let id: UInt32
    let name: String
    let isMain: Bool

    init(id: UInt32, name: String, isMain: Bool) {
        self.id = id
        self.name = String(name.prefix(Self.maximumNameLength))
        self.isMain = isMain
    }
}

/// Where the Mac's screen sits inside the video when the two don't share an
/// aspect ratio. The picture is fitted with bars, so a touch on the iPad has
/// to be mapped back onto the Mac's screen.
nonisolated struct CanvasLetterbox: Equatable, Sendable {
    /// The picture's frame inside the canvas, from 0 to 1 on both axes.
    let content: CGRect

    /// The largest rectangle of the display's shape that fits the canvas, centered.
    init(display: CGSize, canvas: CGSize) {
        guard display.width > 0, display.height > 0, canvas.width > 0, canvas.height > 0 else {
            content = CGRect(x: 0, y: 0, width: 1, height: 1)
            return
        }

        let scale = min(canvas.width / display.width, canvas.height / display.height)
        let width = display.width * scale / canvas.width
        let height = display.height * scale / canvas.height

        content = CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    /// The picture's frame in the canvas's pixels.
    func pixelRect(in canvas: CGSize) -> CGRect {
        CGRect(
            x: content.minX * canvas.width, y: content.minY * canvas.height,
            width: content.width * canvas.width, height: content.height * canvas.height
        ).integral
    }

    /// The rectangle on the Mac's desktop that a touch across the whole video
    /// covers: the display, stretched out to include the bars. Mapping the
    /// video's 0...1 onto it lands on the right spot of the screen.
    func canvasBounds(forDisplay display: CGRect) -> CGRect {
        CGRect(
            x: display.minX - content.minX / content.width * display.width,
            y: display.minY - content.minY / content.height * display.height,
            width: display.width / content.width, height: display.height / content.height)
    }

    /// A normalized coordinate of the video, moved onto the display and held
    /// to its edge, for touches that land on a bar.
    func displayCoordinate(x: UInt16, y: UInt16) -> (x: UInt16, y: UInt16) {
        let maximum = Double(TouchInput.maxCoordinate)

        func map(_ value: UInt16, origin: Double, length: Double) -> UInt16 {
            let mapped = (Double(value) / maximum - origin) / length

            return UInt16((min(max(mapped, 0), 1) * maximum).rounded())
        }

        return (
            map(x, origin: content.minX, length: content.width),
            map(y, origin: content.minY, length: content.height)
        )
    }
}

/// Clockwise rotation of a macOS display (matching `CGDisplayRotation`).
/// macOS assumes a bound HID touchscreen is physically attached in the panel's
/// native 0-degree orientation and rotates incoming touches by this angle, so
/// touches generated in upright screen space must be pre-rotated back.
nonisolated enum DisplayRotation: Int, Equatable, Sendable {
    case degrees0 = 0
    case degrees90 = 90
    case degrees180 = 180
    case degrees270 = 270

    init(degrees: Double) {
        let quarterTurns = ((Int((degrees / 90).rounded()) % 4) + 4) % 4
        self = Self(rawValue: quarterTurns * 90) ?? .degrees0
    }

    /// Maps upright display coordinates (0...maxCoordinate) into the unrotated
    /// panel coordinates that macOS WindowServer rotates back onto the screen.
    func panelCoordinate(x: UInt16, y: UInt16) -> (x: UInt16, y: UInt16) {
        let maximum = TouchInput.maxCoordinate
        let cx = min(x, maximum)
        let cy = min(y, maximum)

        switch self {
        case .degrees0: return (cx, cy)
        case .degrees90: return (cy, maximum - cx)
        case .degrees180: return (maximum - cx, maximum - cy)
        case .degrees270: return (maximum - cy, cx)
        }
    }
}
