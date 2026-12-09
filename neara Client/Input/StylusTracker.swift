//
//  StylusTracker.swift
//  neara Client
//
//  Created by Helloyunho on 12/6/26.
//

import UIKit

@MainActor final class StylusTracker {
    // MARK: - Private Properties

    private var activeTouch: ObjectIdentifier?
    private var isHovering = false

    private var lastNormalizedPosition: (x: UInt16, y: UInt16) = (0, 0)

    private var lastEmittedInput: StylusInput?
    private var lastReportedToolMode: PencilToolMode?
    private var pendingOutOfRangeTask: Task<Void, Never>?

    private var modifierFlags: StylusFlags {
        var flags: StylusFlags = []
        if isEraserActive { flags.insert(.eraser) }
        if isBarrelPressed { flags.insert(.barrelSwitch) }
        return flags
    }

    // MARK: - Private Methods

    private func emitInteractionUpdate(hoverPose: UIPencilHoverPose?, videoRect: CGRect) {
        var position = lastNormalizedPosition
        var tilt: (x: Int8, y: Int8) = (lastEmittedInput?.tiltX ?? 0, lastEmittedInput?.tiltY ?? 0)
        var twist = lastEmittedInput?.twist ?? 0
        var hasValidPose = false

        if let pose = hoverPose, videoRect.contains(pose.location),
            let normalized = TouchCoordinateMapper.normalize(pose.location, in: videoRect)
        {
            position = normalized
            lastNormalizedPosition = normalized
            tilt = StylusInput.tiltDegrees(
                altitude: Double(pose.altitudeAngle), azimuthUnitVector: pose.azimuthUnitVector)
            twist = StylusInput.normalizeTwist(rollRadians: Double(pose.rollAngle))
            hasValidPose = true
        }

        guard activeTouch != nil || isHovering || hasValidPose else { return }

        let isTipDown = activeTouch != nil
        let pressure = isTipDown ? (lastEmittedInput?.pressure ?? 1) : 0
        var flags: StylusFlags = isTipDown ? [.tip, .inRange] : [.inRange]
        flags.formUnion(modifierFlags)

        emit(
            StylusInput(
                flags: flags, x: position.x, y: position.y, pressure: pressure, tiltX: tilt.x,
                tiltY: tilt.y, twist: twist))
    }

    private func makeInput(from touch: UITouch, in view: UIView, videoRect: CGRect, isTipDown: Bool)
        -> StylusInput?
    {
        let point = touch.preciseLocation(in: view)
        guard let normalized = TouchCoordinateMapper.normalize(point, in: videoRect) else {
            return nil
        }

        lastNormalizedPosition = normalized

        let pressure =
            isTipDown
            ? max(
                1,
                StylusInput.normalizePressure(
                    force: Double(touch.force),
                    maximumPossibleForce: Double(touch.maximumPossibleForce))) : 0
        let tilt = StylusInput.tiltDegrees(
            altitude: Double(touch.altitudeAngle),
            azimuthUnitVector: touch.azimuthUnitVector(in: view))
        let twist = StylusInput.normalizeTwist(rollRadians: Double(touch.rollAngle))

        var flags: StylusFlags = isTipDown ? [.tip, .inRange] : [.inRange]
        flags.formUnion(modifierFlags)

        return StylusInput(
            flags: flags, x: normalized.x, y: normalized.y, pressure: pressure, tiltX: tilt.x,
            tiltY: tilt.y, twist: twist)
    }

    private func cancelPendingOutOfRangeRelease() {
        pendingOutOfRangeTask?.cancel()
        pendingOutOfRangeTask = nil
    }

    private func scheduleOutOfRangeRelease() {
        cancelPendingOutOfRangeRelease()
        pendingOutOfRangeTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return }

            guard let self, self.activeTouch == nil, !self.isHovering else { return }

            self.pendingOutOfRangeTask = nil
            self.emitReleaseAtLastPosition()
        }
    }

    private func coalescedInputs(
        for touch: UITouch, event: UIEvent?, in view: UIView, videoRect: CGRect, isTipDown: Bool
    ) -> [StylusInput] {
        let touches = event?.coalescedTouches(for: touch) ?? [touch]
        var inputs: [StylusInput] = []
        inputs.reserveCapacity(touches.count)

        for sample in touches {
            if let input = makeInput(
                from: sample, in: view, videoRect: videoRect, isTipDown: isTipDown)
            {
                inputs.append(input)
            }
        }

        return inputs
    }

    private func emit(_ input: StylusInput) { emitBatch([input]) }

    private func emitBatch(_ inputs: [StylusInput]) {
        var filtered: [StylusInput] = []
        filtered.reserveCapacity(inputs.count)

        for input in inputs {
            guard input != lastEmittedInput else { continue }

            lastEmittedInput = input
            filtered.append(input)
        }

        guard !filtered.isEmpty else { return }

        if filtered.contains(where: { !$0.flags.isEmpty }) {
            reportPencilToolMode(isEraserActive ? .eraser : .pencil)
        }
        onStylusInputs?(filtered)
    }

    private func reportPencilToolMode(_ mode: PencilToolMode?) {
        guard mode != lastReportedToolMode else { return }
        lastReportedToolMode = mode
        onPencilToolModeChanged?(mode)
    }

    private func emitReleaseAtLastPosition() {
        emit(
            StylusInput(
                flags: [], x: lastNormalizedPosition.x, y: lastNormalizedPosition.y, pressure: 0,
                tiltX: 0, tiltY: 0, twist: 0))
    }

    // MARK: - Properties

    private(set) var isEraserActive = false
    private(set) var isBarrelPressed = false
    var onStylusInputs: (([StylusInput]) -> Void)?
    var onPencilToolModeChanged: ((PencilToolMode?) -> Void)?

    // MARK: - Methods

    func began(
        _ touches: Set<UITouch>, with event: UIEvent? = nil, in view: UIView, videoRect: CGRect
    ) {
        for touch in touches {
            let identity = ObjectIdentifier(touch)
            let point = touch.preciseLocation(in: view)

            guard activeTouch == nil || activeTouch == identity, videoRect.contains(point) else {
                continue
            }

            let samples = coalescedInputs(
                for: touch, event: event, in: view, videoRect: videoRect, isTipDown: true)
            guard !samples.isEmpty else { continue }

            cancelPendingOutOfRangeRelease()
            activeTouch = identity
            isHovering = false
            emitBatch(samples)
            break
        }
    }

    func moved(
        _ touches: Set<UITouch>, with event: UIEvent? = nil, in view: UIView, videoRect: CGRect
    ) {
        guard let activeTouch,
            let touch = touches.first(where: { ObjectIdentifier($0) == activeTouch })
        else { return }

        let samples = coalescedInputs(
            for: touch, event: event, in: view, videoRect: videoRect, isTipDown: true)
        guard !samples.isEmpty else { return }

        cancelPendingOutOfRangeRelease()
        emitBatch(samples)
    }

    func ended(
        _ touches: Set<UITouch>, with event: UIEvent? = nil, in view: UIView, videoRect: CGRect
    ) {
        guard let activeTouch,
            let touch = touches.first(where: { ObjectIdentifier($0) == activeTouch })
        else { return }

        self.activeTouch = nil

        var batch: [StylusInput] = []
        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        if coalesced.count > 1 {
            for intermediate in coalesced.dropLast() {
                if let input = makeInput(
                    from: intermediate, in: view, videoRect: videoRect, isTipDown: true)
                {
                    batch.append(input)
                }
            }
        }

        if let finalInput = makeInput(
            from: coalesced.last ?? touch, in: view, videoRect: videoRect, isTipDown: false)
        {
            batch.append(finalInput)
        } else {
            batch.append(
                StylusInput(
                    flags: StylusFlags.inRange.union(modifierFlags), x: lastNormalizedPosition.x,
                    y: lastNormalizedPosition.y, pressure: 0, tiltX: 0, tiltY: 0, twist: 0))
        }

        emitBatch(batch)
        scheduleOutOfRangeRelease()
    }

    func hoverChanged(_ gesture: UIHoverGestureRecognizer, in view: UIView, videoRect: CGRect) {
        guard activeTouch == nil else { return }

        switch gesture.state {
        case .began, .changed:
            let location = gesture.location(in: view)
            guard videoRect.contains(location),
                let normalized = TouchCoordinateMapper.normalize(location, in: videoRect)
            else {
                if isHovering {
                    isHovering = false
                    scheduleOutOfRangeRelease()
                }
                return
            }

            cancelPendingOutOfRangeRelease()
            lastNormalizedPosition = normalized
            isHovering = true

            let tilt = StylusInput.tiltDegrees(
                altitude: Double(gesture.altitudeAngle),
                azimuthUnitVector: gesture.azimuthUnitVector(in: view))
            let twist = StylusInput.normalizeTwist(rollRadians: Double(gesture.rollAngle))

            emit(
                StylusInput(
                    flags: StylusFlags.inRange.union(modifierFlags), x: normalized.x,
                    y: normalized.y, pressure: 0, tiltX: tilt.x, tiltY: tilt.y, twist: twist))

        case .ended, .cancelled, .failed:
            if isHovering {
                isHovering = false
                scheduleOutOfRangeRelease()
            }

        default: break
        }
    }

    func toggleEraser(hoverPose: UIPencilHoverPose?, in view: UIView, videoRect: CGRect) {
        isEraserActive.toggle()
        reportPencilToolMode(isEraserActive ? .eraser : .pencil)
        emitInteractionUpdate(hoverPose: hoverPose, videoRect: videoRect)
        if activeTouch == nil && !isHovering { scheduleOutOfRangeRelease() }
    }

    func handleSqueeze(_ squeeze: UIPencilInteraction.Squeeze, in view: UIView, videoRect: CGRect) {
        switch squeeze.phase {
        case .began:
            guard !isBarrelPressed else { return }

            let hasHoverPoseInRect =
                squeeze.hoverPose.map { videoRect.contains($0.location) } ?? false
            guard activeTouch != nil || isHovering || hasHoverPoseInRect else { return }

            cancelPendingOutOfRangeRelease()
            isBarrelPressed = true
            emitInteractionUpdate(hoverPose: squeeze.hoverPose, videoRect: videoRect)

        case .changed:
            guard isBarrelPressed else { return }

            emitInteractionUpdate(hoverPose: squeeze.hoverPose, videoRect: videoRect)

        case .ended, .cancelled:
            guard isBarrelPressed else { return }

            isBarrelPressed = false
            emitInteractionUpdate(hoverPose: squeeze.hoverPose, videoRect: videoRect)
            if activeTouch == nil && !isHovering { scheduleOutOfRangeRelease() }

        @unknown default: break
        }
    }

    func cancel() {
        let hadState =
            activeTouch != nil || isHovering || isBarrelPressed || pendingOutOfRangeTask != nil
        cancelPendingOutOfRangeRelease()
        activeTouch = nil
        isHovering = false
        isBarrelPressed = false

        if hadState { emitReleaseAtLastPosition() }
    }

    func reset() {
        cancelPendingOutOfRangeRelease()
        activeTouch = nil
        isHovering = false
        isBarrelPressed = false
        isEraserActive = false
        lastEmittedInput = nil
        reportPencilToolMode(nil)
    }
}
