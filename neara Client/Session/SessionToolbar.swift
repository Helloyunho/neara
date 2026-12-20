//
//  SessionToolbar.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import SwiftUI

enum ModifierBarMode: String, CaseIterable, Equatable {
    case fixed
    case overlay

    var label: String {
        switch self {
        case .fixed:
            return String(
                localized: "Fixed", comment: "Modifier bar mode: always shown below the screen.")
        case .overlay:
            return String(
                localized: "Overlay", comment: "Modifier bar mode: floats over the screen.")
        }
    }
}

enum PencilToolMode: Equatable {
    case pencil
    case eraser
}

enum ToolbarEdge: Equatable {
    case top
    case bottom
    case leading
    case trailing
}

struct SessionToolbar: View {
    // MARK: - Private Properties

    @Namespace private var glassNamespace

    private var toggleOnLeading: Bool { edge == .leading }

    // MARK: - Private Methods

    private func toolbarButton(
        systemImage: String, tint: Color, isActive: Bool, isDisabled: Bool = false,
        label: LocalizedStringKey,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isActive ? Color.white : tint).frame(width: 36, height: 36)
                .background(isActive ? Color.brand : Color.clear, in: Circle())
        }.buttonStyle(.plain).disabled(isDisabled).opacity(isDisabled ? 0.35 : 1.0)
            .accessibilityLabel(label).accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var actionsCapsule: some View {
        HStack(spacing: 4) {
            toolbarButton(
                systemImage: "xmark", tint: .red, isActive: false, label: "Disconnect",
                action: onDisconnect)

            Divider().frame(height: 20).overlay(Color.white.opacity(0.2)).padding(
                .horizontal, 2)

            toolbarButton(
                systemImage: isKeyboardShown ? "keyboard.chevron.compact.down" : "keyboard",
                tint: .white, isActive: isKeyboardShown, isDisabled: !hasKeyboardPermission,
                label: isKeyboardShown ? "Hide on-screen keyboard" : "Show on-screen keyboard",
                action: onToggleKeyboard)

            if showsModifierBarToggle {
                toolbarButton(
                    systemImage: "command", tint: .white, isActive: isModifierBarShown,
                    isDisabled: !hasKeyboardPermission,
                    label: isModifierBarShown ? "Hide modifier keys" : "Show modifier keys",
                    action: onToggleModifierBar)
            }

            toolbarButton(
                systemImage: "dock.rectangle", tint: .white, isActive: false,
                isDisabled: !hasKeyboardPermission, label: "Toggle Dock", action: onToggleDock)

            toolbarButton(
                systemImage: "square.grid.3x3", tint: .white, isActive: false,
                isDisabled: !hasKeyboardPermission, label: "Open Launchpad",
                action: onOpenLaunchpad)

            toolbarButton(
                systemImage: "scope", tint: .white, isActive: false,
                isDisabled: !hasTouchPermission, label: "Move cursor to bottom",
                action: onCenterCursor)

            if showsTrackpadToggle {
                toolbarButton(
                    systemImage: "rectangle.and.hand.point.up.left", tint: .white,
                    isActive: isTrackpadShown, isDisabled: !hasTouchPermission,
                    label: isTrackpadShown ? "Hide trackpad" : "Show trackpad",
                    action: onToggleTrackpad)
            }

            if showsFileButton {
                toolbarButton(
                    systemImage: "square.and.arrow.up", tint: .white, isActive: false,
                    label: "Send file to Mac", action: onSendFile)
            }

            if showsUnlock {
                toolbarButton(
                    systemImage: "lock.open", tint: .white, isActive: isUnlocking,
                    isDisabled: isUnlocking, label: "Unlock Mac", action: onUnlock)
            }

            Divider().frame(height: 20).overlay(Color.white.opacity(0.2)).padding(
                .horizontal, 2)

            toolbarButton(
                systemImage: "slider.horizontal.3", tint: .white, isActive: false,
                label: "Session settings", action: onOpenSettings)

            toolbarButton(
                systemImage: "speedometer", tint: .white, isActive: isStatsShown,
                label: isStatsShown ? "Hide performance stats" : "Show performance stats",
                action: onToggleStats)
        }
        .padding(.horizontal, 6)
        .frame(height: 44)
        .fixedSizeScrollView(.horizontal, showsIndicators: false)
        .clipShape(Capsule())
        .glassEffect(.regular, in: Capsule())
        .glassEffectID("actions", in: glassNamespace)
        .glassEffectTransition(.matchedGeometry)
    }

    private var collapsedToggleSymbol: String {
        switch pencilToolMode {
        case .pencil: return "pencil.tip"
        case .eraser: return "eraser.fill"
        case nil: return "ellipsis"
        }
    }

    private var toggleButton: some View {
        let collapseSymbol = toggleOnLeading ? "chevron.left" : "chevron.right"
        let symbolName = isCollapsed ? collapsedToggleSymbol : collapseSymbol
        let tint: Color = (isCollapsed && pencilToolMode == .eraser) ? .brand : .white

        return Button {
            withAnimation(.spring(duration: 0.35, bounce: 0.2)) { isCollapsed.toggle() }
        } label: {
            Image(systemName: symbolName)
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: Circle())
        .glassEffectID("toggle", in: glassNamespace)
        .accessibilityLabel(isCollapsed ? "Expand session toolbar" : "Collapse session toolbar")
    }

    // MARK: - Properties

    @Binding var isCollapsed: Bool

    let edge: ToolbarEdge
    let pencilToolMode: PencilToolMode?
    let hasTouchPermission: Bool
    let hasKeyboardPermission: Bool
    let showsUnlock: Bool
    let isUnlocking: Bool
    let isKeyboardShown: Bool
    let showsModifierBarToggle: Bool
    let isModifierBarShown: Bool
    let isStatsShown: Bool
    let showsTrackpadToggle: Bool
    let isTrackpadShown: Bool
    let showsFileButton: Bool
    let onDisconnect: () -> Void
    let onToggleKeyboard: () -> Void
    let onToggleModifierBar: () -> Void
    let onToggleDock: () -> Void
    let onOpenLaunchpad: () -> Void
    let onCenterCursor: () -> Void
    let onUnlock: () -> Void
    let onOpenSettings: () -> Void
    let onToggleStats: () -> Void
    let onToggleTrackpad: () -> Void
    let onSendFile: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 8) {
                if toggleOnLeading {
                    toggleButton
                    if !isCollapsed { actionsCapsule }
                } else {
                    if !isCollapsed { actionsCapsule }
                    toggleButton
                }
            }
        }
    }
}
