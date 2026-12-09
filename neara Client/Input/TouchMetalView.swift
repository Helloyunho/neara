//
//  TouchMetalView.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import MetalKit
import UIKit

private final class MouseButtonGestureRecognizer: UIGestureRecognizer {

    private let requiredButton: UIEvent.ButtonMask

    init(requiredButton: UIEvent.ButtonMask, target: Any?, action: Selector?) {
        self.requiredButton = requiredButton
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard event.buttonMask.contains(requiredButton) else {
            if state == .possible { state = .failed }
            return
        }

        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if state == .began || state == .changed { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if state == .began || state == .changed { state = .ended }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if state == .began || state == .changed { state = .cancelled }
    }
}

final class TouchMetalView: MTKView {
    // MARK: - Private Properties

    private var hoverGesture: UIHoverGestureRecognizer?
    private var pointerHoverGesture: UIHoverGestureRecognizer?
    private var rightClickGesture: MouseButtonGestureRecognizer?
    private var middleClickGesture: MouseButtonGestureRecognizer?
    private var continuousScrollGesture: UIPanGestureRecognizer?
    private var discreteScrollGesture: UIPanGestureRecognizer?
    private var pencilInteraction: UIPencilInteraction?
    private var pointerInteraction: UIPointerInteraction?

    // MARK: - Private Methods

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        guard let videoRect else { return }

        stylusTracker.hoverChanged(gesture, in: self, videoRect: videoRect)
    }

    @objc private func handlePointerHover(_ gesture: UIHoverGestureRecognizer) {
        guard let videoRect else { return }

        mouseTracker.hoverChanged(gesture, in: self, videoRect: videoRect)
    }

    @objc private func handleRightClick(_ gesture: UIGestureRecognizer) {
        guard let videoRect else { return }

        mouseTracker.buttonGestureChanged(
            gesture, button: .rightButton, in: self, videoRect: videoRect)
    }

    @objc private func handleMiddleClick(_ gesture: UIGestureRecognizer) {
        guard let videoRect else { return }

        mouseTracker.buttonGestureChanged(
            gesture, button: .middleButton, in: self, videoRect: videoRect)
    }

    @objc private func handleContinuousScroll(_ gesture: UIPanGestureRecognizer) {
        guard let videoRect else { return }

        mouseTracker.scrollChanged(gesture, continuous: true, in: self, videoRect: videoRect)
    }

    @objc private func handleDiscreteScroll(_ gesture: UIPanGestureRecognizer) {
        guard let videoRect else { return }

        mouseTracker.scrollChanged(gesture, continuous: false, in: self, videoRect: videoRect)
    }

    // MARK: - Properties

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    let touchTracker = TouchTracker()
    let stylusTracker = StylusTracker()
    let mouseTracker = MouseTracker()

    var videoSize = CGSize(width: 1920, height: 1080)

    var videoRect: CGRect? { TouchCoordinateMapper.videoRect(in: bounds, videoSize: videoSize) }

    var onNormalizedContactsChanged: (([NormalizedTouchContact]) -> Void)?
    var onStylusInputs: (([StylusInput]) -> Void)?
    var onPencilToolModeChanged: ((PencilToolMode?) -> Void)?
    var onMouseInputs: (([MouseInput]) -> Void)?
    var onActiveTouchesChanged: (([TouchCursorPoint]) -> Void)?

    // MARK: - Methods

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let videoRect else { return }

        let pencilTouches = touches.filter { $0.type == .pencil }
        let mouseTouches = touches.filter { $0.type == .indirectPointer }
        let fingerTouches = touches.filter { $0.type != .pencil && $0.type != .indirectPointer }

        if !fingerTouches.isEmpty {
            touchTracker.began(fingerTouches, in: self, videoRect: videoRect)
        }
        if !pencilTouches.isEmpty {
            stylusTracker.began(pencilTouches, with: event, in: self, videoRect: videoRect)
        }
        if !mouseTouches.isEmpty {
            mouseTracker.began(mouseTouches, with: event, in: self, videoRect: videoRect)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let pencilTouches = touches.filter { $0.type == .pencil }
        let mouseTouches = touches.filter { $0.type == .indirectPointer }
        let fingerTouches = touches.filter { $0.type != .pencil && $0.type != .indirectPointer }

        if !fingerTouches.isEmpty { touchTracker.moved(fingerTouches, in: self) }
        if !pencilTouches.isEmpty, let videoRect {
            stylusTracker.moved(pencilTouches, with: event, in: self, videoRect: videoRect)
        }
        if !mouseTouches.isEmpty, let videoRect {
            mouseTracker.moved(mouseTouches, with: event, in: self, videoRect: videoRect)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let pencilTouches = touches.filter { $0.type == .pencil }
        let mouseTouches = touches.filter { $0.type == .indirectPointer }
        let fingerTouches = touches.filter { $0.type != .pencil && $0.type != .indirectPointer }

        if !fingerTouches.isEmpty { touchTracker.ended(fingerTouches, in: self) }
        if !pencilTouches.isEmpty, let videoRect {
            stylusTracker.ended(pencilTouches, with: event, in: self, videoRect: videoRect)
        }
        if !mouseTouches.isEmpty, let videoRect {
            mouseTracker.ended(mouseTouches, with: event, in: self, videoRect: videoRect)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let pencilTouches = touches.filter { $0.type == .pencil }
        let mouseTouches = touches.filter { $0.type == .indirectPointer }
        let fingerTouches = touches.filter { $0.type != .pencil && $0.type != .indirectPointer }

        if !fingerTouches.isEmpty { touchTracker.ended(fingerTouches, in: self) }
        if !pencilTouches.isEmpty, let videoRect {
            stylusTracker.ended(pencilTouches, with: event, in: self, videoRect: videoRect)
        }
        if !mouseTouches.isEmpty, let videoRect {
            mouseTracker.ended(mouseTouches, with: event, in: self, videoRect: videoRect)
        }
    }

    func configureTouchTracking() {
        if hoverGesture == nil {
            let recognizer = UIHoverGestureRecognizer(
                target: self, action: #selector(handleHover(_:)))
            recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            addGestureRecognizer(recognizer)
            hoverGesture = recognizer
        }

        if pointerHoverGesture == nil {
            let recognizer = UIHoverGestureRecognizer(
                target: self, action: #selector(handlePointerHover(_:)))
            recognizer.allowedTouchTypes = [
                NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)
            ]
            addGestureRecognizer(recognizer)
            pointerHoverGesture = recognizer
        }

        if rightClickGesture == nil {
            let recognizer = MouseButtonGestureRecognizer(
                requiredButton: .secondary, target: self, action: #selector(handleRightClick(_:)))
            addGestureRecognizer(recognizer)
            rightClickGesture = recognizer
        }

        if middleClickGesture == nil {
            let recognizer = MouseButtonGestureRecognizer(
                requiredButton: .button(3), target: self, action: #selector(handleMiddleClick(_:)))
            addGestureRecognizer(recognizer)
            middleClickGesture = recognizer
        }

        if continuousScrollGesture == nil {
            let recognizer = UIPanGestureRecognizer(
                target: self, action: #selector(handleContinuousScroll(_:)))
            recognizer.allowedTouchTypes = []
            recognizer.allowedScrollTypesMask = .continuous
            recognizer.cancelsTouchesInView = false
            addGestureRecognizer(recognizer)
            continuousScrollGesture = recognizer
        }

        if discreteScrollGesture == nil {
            let recognizer = UIPanGestureRecognizer(
                target: self, action: #selector(handleDiscreteScroll(_:)))
            recognizer.allowedTouchTypes = []
            recognizer.allowedScrollTypesMask = .discrete
            recognizer.cancelsTouchesInView = false
            addGestureRecognizer(recognizer)
            discreteScrollGesture = recognizer
        }

        if pencilInteraction == nil {
            let interaction = UIPencilInteraction(delegate: self)
            addInteraction(interaction)
            pencilInteraction = interaction
        }

        if pointerInteraction == nil {
            let interaction = UIPointerInteraction(delegate: self)
            addInteraction(interaction)
            pointerInteraction = interaction
        }

        stylusTracker.onStylusInputs = { [weak self] inputs in self?.onStylusInputs?(inputs) }
        stylusTracker.onPencilToolModeChanged = { [weak self] mode in
            self?.onPencilToolModeChanged?(mode)
        }

        mouseTracker.onMouseInputs = { [weak self] inputs in self?.onMouseInputs?(inputs) }

        touchTracker.onContactsChanged = { [weak self] contacts in

            guard let self, let rect = self.videoRect else {
                self?.onActiveTouchesChanged?([])
                return
            }

            let activeCursors = contacts.filter(\.isTouching).map { contact in
                TouchCursorPoint(
                    id: contact.id,
                    position: CGPoint(
                        x: min(max(contact.position.x, rect.minX), rect.maxX),
                        y: min(max(contact.position.y, rect.minY), rect.maxY)))
            }
            self.onActiveTouchesChanged?(activeCursors)

            var normalizedContacts: [NormalizedTouchContact] = []

            for contact in contacts {
                guard let position = TouchCoordinateMapper.normalize(contact.position, in: rect)
                else { return }

                normalizedContacts.append(
                    NormalizedTouchContact(
                        id: contact.id, x: position.x, y: position.y, isTouching: contact.isTouching
                    ))
            }

            self.onNormalizedContactsChanged?(normalizedContacts)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()

        if window == nil { cancelTouchTracking() }
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()

        if superview == nil { cancelTouchTracking() }
    }

    func cancelTouchTracking() {
        touchTracker.cancelAll()
        stylusTracker.cancel()
        mouseTracker.cancel()
        onActiveTouchesChanged?([])
    }

    func resetTouchTracking() {
        touchTracker.reset()
        stylusTracker.reset()
        mouseTracker.reset()
        onActiveTouchesChanged?([])
    }
}

extension TouchMetalView: UIPencilInteractionDelegate {
    func pencilInteraction(
        _ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap
    ) {
        guard let videoRect else { return }

        stylusTracker.toggleEraser(hoverPose: tap.hoverPose, in: self, videoRect: videoRect)
    }

    func pencilInteraction(
        _ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze
    ) {
        guard let videoRect else { return }

        stylusTracker.handleSqueeze(squeeze, in: self, videoRect: videoRect)
    }
}

extension TouchMetalView: UIPointerInteractionDelegate {
    func pointerInteraction(
        _ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest,
        defaultRegion: UIPointerRegion
    ) -> UIPointerRegion? {
        guard let videoRect, videoRect.contains(request.location) else { return nil }

        return UIPointerRegion(rect: videoRect, identifier: "neara.video")
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion)
        -> UIPointerStyle?
    { .hidden() }
}
