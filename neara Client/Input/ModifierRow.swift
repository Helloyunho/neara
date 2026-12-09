//
//  ModifierRow.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SwiftUI
import UIKit

private enum ModifierRowKey: Hashable, CaseIterable {
    // MARK: - Cases

    case escape
    case control
    case option
    case command
    case shift
    case fn
    case tab
    case leftArrow
    case upArrow
    case downArrow
    case rightArrow

    // MARK: - Properties

    var label: String {
        switch self {
        case .escape: "esc"
        case .control: "⌃"
        case .option: "⌥"
        case .command: "⌘"
        case .shift: "⇧"
        case .fn: "fn"
        case .tab: "⇥"
        case .leftArrow: "←"
        case .upArrow: "↑"
        case .downArrow: "↓"
        case .rightArrow: "→"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .escape: String(localized: "Escape")
        case .control: String(localized: "Control")
        case .option: String(localized: "Option")
        case .command: String(localized: "Command")
        case .shift: String(localized: "Shift")
        case .fn: String(localized: "Function")
        case .tab: String(localized: "Tab", comment: "Accessibility label for the Tab key.")
        case .leftArrow: String(localized: "Left arrow")
        case .upArrow: String(localized: "Up arrow")
        case .downArrow: String(localized: "Down arrow")
        case .rightArrow: String(localized: "Right arrow")
        }
    }

    var isSymbol: Bool {
        switch self {
        case .escape, .fn: return false
        default: return true
        }
    }

    var latchKey: ModifierLatch.Key? {
        switch self {
        case .control: .control
        case .option: .option
        case .command: .command
        case .shift: .shift
        case .fn: .fn
        default: nil
        }
    }

    var momentaryUsage: UInt8? {
        switch self {
        case .escape: 0x29
        case .tab: 0x2B
        case .rightArrow: 0x4F
        case .leftArrow: 0x50
        case .downArrow: 0x51
        case .upArrow: 0x52
        default: nil
        }
    }
}

private final class ModifierRowKeyCapView: UIView {

    let label = UILabel()
    let lockDot = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)

        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        clipsToBounds = true
        isUserInteractionEnabled = false

        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        lockDot.backgroundColor = .white
        lockDot.layer.cornerRadius = 2.5
        lockDot.isHidden = true
        lockDot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(lockDot)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            lockDot.widthAnchor.constraint(equalToConstant: 5),
            lockDot.heightAnchor.constraint(equalToConstant: 5),
            lockDot.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            lockDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class ModifierRowStripUIView: UIView {
    // MARK: - Private Properties

    private let clock = ContinuousClock()
    private let accentFill = UIColor(Color.brand)
    private let accentOutline = UIColor(Color.brand.opacity(0.8))
    private let idleFill = UIColor.white.withAlphaComponent(0.12)

    private weak var sender: SessionKeyboardSender?
    private weak var touchSender: SessionTouchSender?

    private var latch = ModifierLatch()
    private var activeTouches: [ObjectIdentifier: ModifierRowKey] = [:]
    private var keyViews: [ModifierRowKey: ModifierRowKeyCapView] = [:]
    private var orderedKeyViews: [ModifierRowKeyCapView] = []
    private var enabled = false
    private var lastResetToken: UUID?

    private var momentaryKeys: Set<UInt8> {
        var keys = Set<UInt8>()
        for key in activeTouches.values { if let usage = key.momentaryUsage { keys.insert(usage) } }
        return keys
    }

    // MARK: - Private Methods

    private func buildInterface() {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 5
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        for key in ModifierRowKey.allCases {
            let cap = ModifierRowKeyCapView()
            cap.label.text = key.label
            cap.label.font = .systemFont(ofSize: key.isSymbol ? 17 : 14, weight: .medium)
            cap.isAccessibilityElement = true
            cap.accessibilityLabel = key.accessibilityLabel
            cap.accessibilityTraits = .button

            keyViews[key] = cap
            orderedKeyViews.append(cap)
            stack.addArrangedSubview(cap)
        }

        accessibilityElements = orderedKeyViews
        updateAppearance()
    }

    private func rowKey(at point: CGPoint) -> ModifierRowKey? {
        for (key, view) in keyViews {
            let rect = view.convert(view.bounds, to: self)
            if rect.contains(point) { return key }
        }
        return nil
    }

    private func publish() {
        updateAppearance()

        guard enabled, sender?.isActive == true else { return }

        sender?.setRowState(modifiers: latch.modifierMask, fn: latch.fnActive, keys: momentaryKeys)
    }

    private func handleOrdinaryInputCommitted() {
        guard enabled else { return }

        latch.ordinaryInputCommitted()
        publish()
    }

    private func updateAppearance() {
        let pressedMomentary = momentaryKeys
        let interactive = enabled && sender?.isActive == true

        alpha = interactive ? 1.0 : 0.38

        for key in ModifierRowKey.allCases {
            guard let cap = keyViews[key] else { continue }

            if let latchKey = key.latchKey {
                switch latch.state(of: latchKey) {
                case .off: applyCapAppearance(cap, background: idleFill, interactive: interactive)
                case .oneShot:
                    applyCapAppearance(
                        cap, background: accentFill.withAlphaComponent(0.24),
                        borderColor: accentOutline,
                        accessibilityValue: String(
                            localized: "one-shot",
                            comment:
                                "Accessibility value: the modifier applies to the next key press only."
                        ), selected: true,
                        interactive: interactive)
                case .held:
                    applyCapAppearance(
                        cap, background: accentFill,
                        accessibilityValue: String(
                            localized: "held",
                            comment: "Accessibility value: the modifier key is held down."),
                        selected: true,
                        interactive: interactive)
                case .locked:
                    applyCapAppearance(
                        cap, background: accentFill, showLockDot: true,
                        accessibilityValue: String(
                            localized: "locked",
                            comment: "Accessibility value: the modifier key is locked on."),
                        selected: true, interactive: interactive)
                }
            } else if let usage = key.momentaryUsage {
                let pressed = pressedMomentary.contains(usage)
                applyCapAppearance(
                    cap, background: pressed ? accentFill : idleFill,
                    accessibilityValue: pressed ? String(localized: "Pressed") : nil,
                    interactive: interactive)
            }
        }
    }

    private func applyCapAppearance(
        _ cap: ModifierRowKeyCapView, background: UIColor, borderColor: UIColor? = nil,
        showLockDot: Bool = false, accessibilityValue: String? = nil, selected: Bool = false,
        interactive: Bool
    ) {
        cap.backgroundColor = background
        cap.layer.borderWidth = borderColor != nil ? 2 : 0
        cap.layer.borderColor = borderColor?.cgColor
        cap.label.textColor = .white
        cap.lockDot.isHidden = !showLockDot
        cap.accessibilityValue = accessibilityValue

        if !interactive {
            cap.accessibilityTraits = [.button, .notEnabled]
        } else if selected {
            cap.accessibilityTraits = [.button, .selected]
        } else {
            cap.accessibilityTraits = [.button]
        }
    }

    private func finishTouches(_ touches: Set<UITouch>, releaseAt: ContinuousClock.Instant) {
        var didChange = false

        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let key = activeTouches.removeValue(forKey: id) else { continue }

            didChange = true

            if let latchKey = key.latchKey, !activeTouches.values.contains(key) {
                latch.release(latchKey, at: releaseAt)
            }
        }

        if didChange { publish() }
    }

    // MARK: - Initialization

    override init(frame: CGRect) {
        super.init(frame: frame)

        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = false

        buildInterface()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Methods

    func configure(
        sender newSender: SessionKeyboardSender?, touchSender newTouchSender: SessionTouchSender?,
        enabled newEnabled: Bool, resetToken: UUID?
    ) {
        let senderChanged = sender !== newSender
        let touchSenderChanged = touchSender !== newTouchSender
        let tokenChanged = resetToken != nil && resetToken != lastResetToken
        let becameDisabled = enabled && !newEnabled

        if senderChanged || becameDisabled || tokenChanged { releaseAll() }

        if senderChanged {
            sender?.onOrdinaryKeyReleased = nil
            sender = newSender
        }

        if touchSenderChanged {
            touchSender?.onAllContactsEnded = nil
            touchSender = newTouchSender
        }

        enabled = newEnabled
        if let resetToken { lastResetToken = resetToken }

        if enabled, sender?.isActive == true {
            sender?.onOrdinaryKeyReleased = { [weak self] in self?.handleOrdinaryInputCommitted() }
            touchSender?.onAllContactsEnded = { [weak self] in self?.handleOrdinaryInputCommitted()
            }
        } else {
            sender?.onOrdinaryKeyReleased = nil
            touchSender?.onAllContactsEnded = nil
        }

        updateAppearance()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard enabled, sender?.isActive == true else { return }

        let now = clock.now

        for touch in touches {
            guard let key = rowKey(at: touch.location(in: self)) else { continue }

            let id = ObjectIdentifier(touch)
            let alreadyHeld = activeTouches.values.contains(key)
            activeTouches[id] = key

            if !alreadyHeld, let latchKey = key.latchKey { latch.press(latchKey, at: now) }
        }

        publish()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches, releaseAt: clock.now)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches, releaseAt: clock.now.advanced(by: ModifierLatch.holdThreshold))
    }

    func releaseAll() {
        activeTouches.removeAll()
        latch.releaseAll()
        sender?.setRowState(modifiers: 0, fn: false, keys: [])
        updateAppearance()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()

        if window == nil { releaseAll() }
    }
}

private struct ModifierRowStrip: UIViewRepresentable {

    let sender: SessionKeyboardSender?
    let touchSender: SessionTouchSender?
    let enabled: Bool

    let resetToken: UUID

    static func dismantleUIView(_ uiView: ModifierRowStripUIView, coordinator: ()) {
        uiView.releaseAll()
        uiView.configure(sender: nil, touchSender: nil, enabled: false, resetToken: nil)
    }

    func makeUIView(context: Context) -> ModifierRowStripUIView {
        let view = ModifierRowStripUIView(frame: .zero)
        view.configure(
            sender: sender, touchSender: touchSender, enabled: enabled, resetToken: resetToken)
        return view
    }

    func updateUIView(_ uiView: ModifierRowStripUIView, context: Context) {
        uiView.configure(
            sender: sender, touchSender: touchSender, enabled: enabled, resetToken: resetToken)
    }
}

struct ModifierRow: View {
    static let contentHeight: CGFloat = 44

    let sender: SessionKeyboardSender?
    let touchSender: SessionTouchSender?
    let enabled: Bool
    let isKeyboardShown: Bool
    let isOverlay: Bool
    let resetToken: UUID
    let onToggleKeyboard: () -> Void

    var body: some View {
        let content = HStack(spacing: 6) {
            ModifierRowStrip(
                sender: sender, touchSender: touchSender, enabled: enabled, resetToken: resetToken
            ).frame(maxWidth: .infinity).frame(height: 36)

            Button(action: onToggleKeyboard) {
                Image(systemName: isKeyboardShown ? "keyboard.chevron.compact.down" : "keyboard")
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(.white).frame(
                        width: 44, height: 36
                    ).background(
                        isKeyboardShown ? Color.brand : Color.white.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1.0 : 0.38)
                .accessibilityLabel(
                    isKeyboardShown ? "Hide on-screen keyboard" : "Show on-screen keyboard")
        }.padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: Self.contentHeight)

        if isOverlay {
            content
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
        } else {
            content
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)
                }
                .background(Color(white: 0.11).ignoresSafeArea(edges: .bottom))
        }
    }
}
