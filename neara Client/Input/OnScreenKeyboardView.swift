//
//  OnScreenKeyboardView.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import SwiftUI
import UIKit

final class OnScreenKeyboardUIView: UIView {
    // MARK: - Private Properties

    private let keyboardLayout = OnScreenKeyboardLayout.macWithFunctionRow

    private let accent = UIColor(
        red: 146.0 / 255.0, green: 121.0 / 255.0, blue: 206.0 / 255.0, alpha: 1)

    private let spacing: CGFloat = 4
    private let inset: CGFloat = 4

    private var tracker = OnScreenKeyboardTracker<ObjectIdentifier>()
    private var keyViews: [OnScreenKeyAction: UILabel] = [:]

    // MARK: - Private Methods

    private func updateLegends() {
        let modifiers = effectiveModifiers | tracker.pressedModifiers

        let shifted = modifiers & 0x22 != 0
        let fn = effectiveFn || tracker.pressedFn

        for key in keyboardLayout.keys {
            keyViews[key.action]?.text = key.displayLabel(shifted: shifted, fn: fn)
        }
    }

    private func buildInterface() {
        for key in keyboardLayout.keys {
            let label = UILabel()

            label.text = key.displayLabel(shifted: false)
            label.textAlignment = .center
            label.font = .systemFont(ofSize: 17, weight: .medium)

            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.5

            label.layer.cornerRadius = 9
            label.layer.cornerCurve = .continuous
            label.layer.borderWidth = 0.5
            label.clipsToBounds = true
            label.isUserInteractionEnabled = false

            addSubview(label)

            keyViews[key.action] = label
        }

        updateAppearance()
        updateLegends()
    }

    private func unitWidth(for width: CGFloat, maximumHeight: CGFloat? = nil) -> CGFloat {
        let available = width - inset * 2
        let rows = keyboardLayout.rows

        guard !rows.isEmpty else { return 0 }

        let widthLimitedUnit =
            rows.map { row in
                let units = row.reduce(CGFloat.zero) { $0 + CGFloat($1.width) }

                let gaps = spacing * CGFloat(row.count - 1)

                return (available - gaps) / units
            }.min() ?? 0

        guard let maximumHeight, maximumHeight.isFinite else { return max(0, widthLimitedUnit) }
        let count = CGFloat(rows.count)
        let heightLimitedUnit = (maximumHeight - inset * 2 - spacing * (count - 1)) / count

        return max(0, min(widthLimitedUnit, heightLimitedUnit))
    }

    // MARK: - Properties

    var onSnapshotChanged: ((OnScreenKeyboardSnapshot) -> Void)?

    var effectiveModifiers: UInt8 = 0 {
        didSet {
            guard oldValue != effectiveModifiers else { return }

            updateLegends()
        }
    }

    var effectiveFn = false {
        didSet {
            guard oldValue != effectiveFn else { return }

            updateLegends()
        }
    }

    // MARK: - Initialization

    override init(frame: CGRect) {
        super.init(frame: frame)

        isMultipleTouchEnabled = true

        buildInterface()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    // MARK: - Methods

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let unit = unitWidth(for: size.width, maximumHeight: size.height > 0 ? size.height : nil)

        let count = CGFloat(keyboardLayout.rows.count)

        return CGSize(width: size.width, height: unit * count + spacing * (count - 1) + inset * 2)
    }
}

extension OnScreenKeyboardUIView {
    override func layoutSubviews() {
        super.layoutSubviews()

        let area = bounds.insetBy(dx: inset, dy: inset)
        let rows = keyboardLayout.rows

        let unitWidth = unitWidth(for: bounds.width, maximumHeight: bounds.height)

        let rowHeight = unitWidth

        guard unitWidth > 0 else {
            keyViews.values.forEach { $0.frame = .zero }
            return
        }

        // Keep the existing row and column
        // positioning code below.

        for (index, row) in rows.enumerated() {
            let totalWidth =
                row.reduce(CGFloat.zero) { $0 + CGFloat($1.width) * unitWidth } + spacing
                * CGFloat(row.count - 1)

            var x = area.midX - totalWidth / 2
            let y = area.minY + CGFloat(index) * (rowHeight + spacing)

            for column in row {
                let width = CGFloat(column.width) * unitWidth
                let keys = column.keys

                guard !keys.isEmpty else { continue }

                let keyHeight =
                    (rowHeight - spacing * CGFloat(keys.count - 1)) / CGFloat(keys.count)

                for (index, key) in keys.enumerated() {
                    let keyY = y + CGFloat(index) * (keyHeight + spacing)

                    keyViews[key.action]?.frame = CGRect(
                        x: x, y: keyY, width: width, height: max(0, keyHeight))
                }

                x += width + spacing
            }
        }
    }
}

extension OnScreenKeyboardUIView {
    // MARK: - Private Methods

    private func action(at point: CGPoint) -> OnScreenKeyAction? {
        keyViews.first { $0.value.frame.contains(point) }?.key
    }

    private func updateAppearance() {
        let snapshot = tracker.snapshot

        for key in keyboardLayout.keys {
            guard let view = keyViews[key.action] else { continue }

            let held: Bool

            switch key.action {
            case .ordinary(let usage): held = snapshot.keys.contains(usage)

            case .modifier(let bit): held = snapshot.modifiers & bit != 0
            case .fn: held = snapshot.fnPressed
            }

            let idleFill = UIColor.white.withAlphaComponent(key.isModifier ? 0.16 : 0.09)
            view.backgroundColor = held ? accent : idleFill
            view.layer.borderColor =
                (held
                ? UIColor.white.withAlphaComponent(0.45)
                : UIColor.white.withAlphaComponent(key.isModifier ? 0.22 : 0.14)).cgColor
            view.textColor = held ? .white : UIColor.white.withAlphaComponent(0.92)
        }
    }

    private func publish(previous: OnScreenKeyboardSnapshot) {
        updateAppearance()
        updateLegends()

        let current = tracker.snapshot

        guard current != previous else { return }

        onSnapshotChanged?(current)
    }

    private func release(_ touches: Set<UITouch>) {
        let previous = tracker.snapshot

        for touch in touches { tracker.end(ObjectIdentifier(touch)) }

        publish(previous: previous)
    }

    // MARK: - Methods

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let previous = tracker.snapshot

        for touch in touches {
            guard let action = action(at: touch.location(in: self)) else { continue }
            tracker.begin(ObjectIdentifier(touch), action: action)
        }

        publish(previous: previous)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches) }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        release(touches)
    }

    func releaseAllTouches() {
        let previous = tracker.snapshot

        tracker.reset()

        publish(previous: previous)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()

        if window == nil { releaseAllTouches() }
    }
}

struct OnScreenKeyboardView: UIViewRepresentable {
    let onSnapshotChanged: (OnScreenKeyboardSnapshot) -> Void

    var effectiveModifiers: UInt8 = 0
    var effectiveFn = false

    static func dismantleUIView(_ uiView: OnScreenKeyboardUIView, coordinator: ()) {
        uiView.releaseAllTouches()
        uiView.onSnapshotChanged = nil
    }

    func makeUIView(context: Context) -> OnScreenKeyboardUIView {
        let view = OnScreenKeyboardUIView(frame: .zero)

        view.effectiveModifiers = effectiveModifiers
        view.effectiveFn = effectiveFn
        view.onSnapshotChanged = onSnapshotChanged

        return view
    }

    func updateUIView(_ uiView: OnScreenKeyboardUIView, context: Context) {
        uiView.effectiveModifiers = effectiveModifiers
        uiView.effectiveFn = effectiveFn
        uiView.onSnapshotChanged = onSnapshotChanged
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, uiView: OnScreenKeyboardUIView, context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }

        return uiView.sizeThatFits(CGSize(width: width, height: proposal.height ?? 0))
    }
}
