//
//  TrackpadSurface.swift
//  neara Client
//
//  Created by Helloyunho on 12/9/26.
//

import SwiftUI
import UIKit

/// Where the virtual pointer is, shared by every trackpad in a session so it
/// doesn't jump when the trackpad moves between the keyboard deck and the overlay.
@MainActor
final class TrackpadCursor {
    // MARK: - Properties

    /// Pointer position as a fraction of the Mac screen, from 0 to 1.
    private(set) var x = 0.5
    private(set) var y = 0.5
    private(set) var buttons: MouseFlags = []

    // MARK: - Private Methods

    private func input(flags: MouseFlags, scrollX: Int16 = 0, scrollY: Int16 = 0) -> MouseInput {
        let maximum = Double(TouchInput.maxCoordinate)
        return MouseInput(
            flags: flags, x: UInt16((x * maximum).rounded()), y: UInt16((y * maximum).rounded()),
            scrollX: scrollX, scrollY: scrollY)
    }

    // MARK: - Methods

    func move(dx: Double, dy: Double, screenSize: CGSize, sender: SessionTouchSender?) {
        guard screenSize.width > 0, screenSize.height > 0 else { return }

        x = min(max(x + dx / screenSize.width, 0), 1)
        y = min(max(y + dy / screenSize.height, 0), 1)
        sender?.sendMouse(input(flags: buttons))
    }

    func click(_ button: MouseFlags, sender: SessionTouchSender?) {
        sender?.sendMouseBatch([input(flags: buttons.union(button)), input(flags: buttons)])
    }

    func setButtons(_ buttons: MouseFlags, sender: SessionTouchSender?) {
        guard self.buttons != buttons else { return }

        self.buttons = buttons
        sender?.sendMouse(input(flags: buttons))
    }

    func scroll(dx: Double, dy: Double, sender: SessionTouchSender?) {
        let scrollX = MouseInput.clampScrollDelta(dx)
        let scrollY = MouseInput.clampScrollDelta(dy)
        guard scrollX != 0 || scrollY != 0 else { return }

        sender?.sendMouse(
            input(
                flags: buttons.union([.hasScroll, .scrollContinuous]), scrollX: scrollX,
                scrollY: scrollY))
    }
}

/// Mac shortcuts that a multi-finger trackpad gesture stands in for.
enum TrackpadShortcut: Equatable {
    case missionControl
    case appExpose
    case spaceLeft
    case spaceRight
    case zoomIn
    case zoomOut

    // HID modifier bits.
    private static let control: UInt8 = 0x01
    private static let command: UInt8 = 0x08

    var modifiers: UInt8 {
        switch self {
        case .missionControl, .appExpose, .spaceLeft, .spaceRight: return Self.control
        case .zoomIn, .zoomOut: return Self.command
        }
    }

    /// HID usage of the key.
    var key: UInt8 {
        switch self {
        case .missionControl: return 0x52
        case .appExpose: return 0x51
        case .spaceLeft: return 0x50
        case .spaceRight: return 0x4F
        case .zoomIn: return 0x2E
        case .zoomOut: return 0x2D
        }
    }

    /// What a three-finger swipe means: the content follows the fingers, so a
    /// swipe left brings in the space to the right.
    static func swipe(_ translation: CGPoint, minimumDistance: CGFloat = 50) -> Self? {
        let distance = max(abs(translation.x), abs(translation.y))
        guard distance >= minimumDistance else { return nil }

        if abs(translation.x) > abs(translation.y) {
            return translation.x < 0 ? .spaceRight : .spaceLeft
        }

        return translation.y < 0 ? .missionControl : .appExpose
    }

    /// How many zoom steps a pinch scale is worth, and which way.
    static func zoom(forScale scale: CGFloat, step: CGFloat = 1.25) -> Self? {
        if scale >= step { return .zoomIn }
        if scale <= 1 / step { return .zoomOut }
        return nil
    }
}

/// A laptop-style trackpad: one finger moves the pointer, a tap clicks, a tap
/// and hold drags, two fingers scroll, right-click or pinch to zoom, and three
/// fingers swipe for Mission Control and Spaces.
struct TrackpadSurface: View {
    let cursor: TrackpadCursor
    let sender: SessionTouchSender?
    let onShortcut: (TrackpadShortcut) -> Void
    /// The size of the Mac screen as it appears on this device, in points.
    let screenSize: CGSize

    var body: some View {
        TrackpadGestureView(
            cursor: cursor, sender: sender, screenSize: screenSize, onShortcut: onShortcut)
            .background(
                Color.white.opacity(0.3), in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
                    Color.white.opacity(0.14), lineWidth: 1)
            }
            .overlay {
                Image(systemName: "cursorarrow.motionlines").font(.system(size: 28))
                    .foregroundStyle(.white.opacity(0.18)).allowsHitTesting(false)
            }
            .opacity(sender?.isActive == true ? 1 : 0.4).accessibilityLabel("Trackpad")
    }
}

private struct TrackpadGestureView: UIViewRepresentable {
    let cursor: TrackpadCursor
    let sender: SessionTouchSender?
    let screenSize: CGSize
    let onShortcut: (TrackpadShortcut) -> Void

    private func update(_ view: TrackpadUIView) {
        view.onShortcut = onShortcut
        view.sender = sender?.isActive == true ? sender : nil
        view.screenSize = screenSize
        view.isUserInteractionEnabled = view.sender != nil
    }

    static func dismantleUIView(_ uiView: TrackpadUIView, coordinator: ()) {
        uiView.releaseButtons()
        uiView.sender = nil
    }

    func makeUIView(context: Context) -> TrackpadUIView {
        let view = TrackpadUIView(cursor: cursor)
        update(view)
        return view
    }

    func updateUIView(_ uiView: TrackpadUIView, context: Context) { update(uiView) }
}

private final class TrackpadUIView: UIView, UIGestureRecognizerDelegate {
    // MARK: - Properties

    private let cursor: TrackpadCursor

    var sender: SessionTouchSender?
    var screenSize = CGSize.zero
    var onShortcut: (TrackpadShortcut) -> Void = { _ in }

    private var pinch: UIPinchGestureRecognizer?

    // MARK: - Initialization

    init(cursor: TrackpadCursor) {
        self.cursor = cursor
        super.init(frame: .zero)

        backgroundColor = .clear
        isMultipleTouchEnabled = true

        let move = UIPanGestureRecognizer(target: self, action: #selector(handleMove))
        move.minimumNumberOfTouches = 1
        move.maximumNumberOfTouches = 1

        let scroll = UIPanGestureRecognizer(target: self, action: #selector(handleScroll))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        let rightTap = UITapGestureRecognizer(target: self, action: #selector(handleRightTap))
        rightTap.numberOfTouchesRequired = 2

        let drag = UILongPressGestureRecognizer(target: self, action: #selector(handleDrag))
        drag.numberOfTapsRequired = 1
        drag.minimumPressDuration = 0.15

        let swipe = UIPanGestureRecognizer(target: self, action: #selector(handleSwipe))
        swipe.minimumNumberOfTouches = 3
        swipe.maximumNumberOfTouches = 3

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch))
        self.pinch = pinch

        for recognizer in [move, scroll, tap, rightTap, drag, swipe, pinch] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: - Private Methods

    @objc private func handleMove(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .began || gesture.state == .changed else { return }

        let delta = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)

        // Faster swipes travel further, like a hardware trackpad.
        let velocity = gesture.velocity(in: self)
        let speed = hypot(velocity.x, velocity.y)
        let gain = 1 + min(speed / 1200, 2)

        cursor.move(dx: delta.x * gain, dy: delta.y * gain, screenSize: screenSize, sender: sender)
    }

    @objc private func handleScroll(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .began || gesture.state == .changed else { return }

        // Two fingers that pinch also drift; that shouldn't scroll the page.
        if pinch?.state == .changed || pinch?.state == .began {
            gesture.setTranslation(.zero, in: self)
            return
        }

        let delta = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)

        cursor.scroll(dx: delta.x, dy: delta.y, sender: sender)
    }

    @objc private func handleSwipe(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .ended,
            let shortcut = TrackpadShortcut.swipe(gesture.translation(in: self))
        else { return }

        onShortcut(shortcut)
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .changed, let shortcut = TrackpadShortcut.zoom(forScale: gesture.scale)
        else { return }

        // Every step is one zoom press, so a long pinch keeps zooming.
        gesture.scale = 1
        onShortcut(shortcut)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }

        cursor.click(.leftButton, sender: sender)
    }

    @objc private func handleRightTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }

        cursor.click(.rightButton, sender: sender)
    }

    @objc private func handleDrag(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began: cursor.setButtons(.leftButton, sender: sender)
        case .ended, .cancelled, .failed: cursor.setButtons([], sender: sender)
        default: break
        }
    }

    // MARK: - Methods

    func releaseButtons() { cursor.setButtons([], sender: sender) }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        // The drag gesture has to run alongside the pan that moves the pointer.
        gestureRecognizer is UILongPressGestureRecognizer
            || other is UILongPressGestureRecognizer || gestureRecognizer is UIPinchGestureRecognizer
            || other is UIPinchGestureRecognizer
    }
}
