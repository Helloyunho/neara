//
//  MouseTracker.swift
//  neara Client
//
//  Created by Helloyunho on 12/6/26.
//

import UIKit

@MainActor final class MouseTracker {
    // MARK: - Private Properties

    private var activeButtons: MouseFlags = []
    private var isPrimaryTouchActive = false
    private var lastPosition: (x: UInt16, y: UInt16) = (0, 0)
    private var hasPosition = false
    private var lastEmittedInput: MouseInput?

    // MARK: - Private Methods

    private func normalizedLocation(_ point: CGPoint, in videoRect: CGRect, requireInside: Bool)
        -> (x: UInt16, y: UInt16)?
    {
        if requireInside && !videoRect.contains(point) { return nil }

        guard let normalized = TouchCoordinateMapper.normalize(point, in: videoRect) else {
            return nil
        }

        lastPosition = normalized
        hasPosition = true
        return normalized
    }

    private func emit(_ input: MouseInput) { emitBatch([input]) }

    private func emitBatch(_ inputs: [MouseInput]) {
        var filtered: [MouseInput] = []
        filtered.reserveCapacity(inputs.count)

        for input in inputs {
            if !input.flags.contains(.hasScroll), input == lastEmittedInput { continue }

            lastEmittedInput = input
            filtered.append(input)
        }

        guard !filtered.isEmpty else { return }

        onMouseInputs?(filtered)
    }

    // MARK: - Properties

    var onMouseInputs: (([MouseInput]) -> Void)?

    // MARK: - Methods

    func hoverChanged(_ gesture: UIHoverGestureRecognizer, in view: UIView, videoRect: CGRect) {
        switch gesture.state {
        case .began, .changed:
            let point = gesture.location(in: view)
            guard let pos = normalizedLocation(point, in: videoRect, requireInside: true) else {
                return
            }

            emit(MouseInput(flags: activeButtons, x: pos.x, y: pos.y, scrollX: 0, scrollY: 0))

        default: break
        }
    }

    func began(_ touches: Set<UITouch>, with event: UIEvent?, in view: UIView, videoRect: CGRect) {
        if let mask = event?.buttonMask, !mask.isEmpty, !mask.contains(.primary) { return }

        guard let touch = touches.first else { return }

        let point = touch.preciseLocation(in: view)
        guard videoRect.contains(point) else { return }

        isPrimaryTouchActive = true
        activeButtons.insert(.leftButton)

        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        var batch: [MouseInput] = []
        batch.reserveCapacity(coalesced.count)

        for sample in coalesced {
            if let pos = normalizedLocation(
                sample.preciseLocation(in: view), in: videoRect, requireInside: false)
            {
                batch.append(
                    MouseInput(flags: activeButtons, x: pos.x, y: pos.y, scrollX: 0, scrollY: 0))
            }
        }

        emitBatch(batch)
    }

    func moved(_ touches: Set<UITouch>, with event: UIEvent?, in view: UIView, videoRect: CGRect) {
        guard isPrimaryTouchActive, let touch = touches.first else { return }

        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        var batch: [MouseInput] = []
        batch.reserveCapacity(coalesced.count)

        for sample in coalesced {
            if let pos = normalizedLocation(
                sample.preciseLocation(in: view), in: videoRect, requireInside: false)
            {
                batch.append(
                    MouseInput(flags: activeButtons, x: pos.x, y: pos.y, scrollX: 0, scrollY: 0))
            }
        }

        emitBatch(batch)
    }

    func ended(_ touches: Set<UITouch>, with event: UIEvent?, in view: UIView, videoRect: CGRect) {
        guard isPrimaryTouchActive, let touch = touches.first else { return }

        isPrimaryTouchActive = false

        var batch: [MouseInput] = []
        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        if coalesced.count > 1 {
            for intermediate in coalesced.dropLast() {
                if let pos = normalizedLocation(
                    intermediate.preciseLocation(in: view), in: videoRect, requireInside: false)
                {
                    batch.append(
                        MouseInput(flags: activeButtons, x: pos.x, y: pos.y, scrollX: 0, scrollY: 0)
                    )
                }
            }
        }

        activeButtons.remove(.leftButton)

        let finalTouch = coalesced.last ?? touch
        let pos =
            normalizedLocation(
                finalTouch.preciseLocation(in: view), in: videoRect, requireInside: false)
            ?? lastPosition

        batch.append(MouseInput(flags: activeButtons, x: pos.x, y: pos.y, scrollX: 0, scrollY: 0))

        emitBatch(batch)
    }

    func buttonGestureChanged(
        _ gesture: UIGestureRecognizer, button: MouseFlags, in view: UIView, videoRect: CGRect
    ) {
        switch gesture.state {
        case .began:
            let point = gesture.location(in: view)
            guard let pos = normalizedLocation(point, in: videoRect, requireInside: true) else {
                return
            }

            activeButtons.insert(button)
            emit(MouseInput(flags: activeButtons, x: pos.x, y: pos.y, scrollX: 0, scrollY: 0))

        case .changed:
            guard activeButtons.contains(button) else { return }

            let point = gesture.location(in: view)
            guard let pos = normalizedLocation(point, in: videoRect, requireInside: false) else {
                return
            }

            emit(MouseInput(flags: activeButtons, x: pos.x, y: pos.y, scrollX: 0, scrollY: 0))

        case .ended, .cancelled, .failed:
            guard activeButtons.contains(button) else { return }

            activeButtons.remove(button)
            let point = gesture.location(in: view)
            let pos = normalizedLocation(point, in: videoRect, requireInside: false) ?? lastPosition
            emit(MouseInput(flags: activeButtons, x: pos.x, y: pos.y, scrollX: 0, scrollY: 0))

        default: break
        }
    }

    func scrollChanged(
        _ gesture: UIPanGestureRecognizer, continuous: Bool, in view: UIView, videoRect: CGRect
    ) {
        guard gesture.state == .began || gesture.state == .changed else { return }

        let delta = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)

        let scrollX = MouseInput.clampScrollDelta(delta.x)
        let scrollY = MouseInput.clampScrollDelta(delta.y)
        guard scrollX != 0 || scrollY != 0 else { return }

        let point = gesture.location(in: view)
        let pos: (x: UInt16, y: UInt16)
        if let normalized = normalizedLocation(point, in: videoRect, requireInside: true) {
            pos = normalized
        } else if hasPosition {
            pos = lastPosition
        } else {
            return
        }

        var flags = activeButtons
        flags.insert(.hasScroll)
        if continuous { flags.insert(.scrollContinuous) }

        emit(MouseInput(flags: flags, x: pos.x, y: pos.y, scrollX: scrollX, scrollY: scrollY))
    }

    func cancel() {
        isPrimaryTouchActive = false
        guard !activeButtons.isEmpty else { return }

        activeButtons = []
        emit(MouseInput(flags: [], x: lastPosition.x, y: lastPosition.y, scrollX: 0, scrollY: 0))
    }

    func reset() {
        activeButtons = []
        isPrimaryTouchActive = false
        hasPosition = false
        lastEmittedInput = nil
    }
}
