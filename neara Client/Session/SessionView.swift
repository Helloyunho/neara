//
//  SessionView.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import CoreGraphics
import Foundation
import SwiftUI
import UIKit
import os

private struct OverlayKeyboardContainer: View {
    @ObservedObject var sender: SessionKeyboardSender
    let owner: UUID

    var body: some View {
        OnScreenKeyboardView(
            onSnapshotChanged: { [weak sender] snapshot in
                sender?.updateVirtualKeyboard(snapshot, owner: owner)
            }, effectiveModifiers: sender.effectiveModifiers, effectiveFn: sender.effectiveFn)
    }
}

struct SessionView: View {
    // MARK: - Private Types

    private struct RemotePreviewIdentity: Hashable {
        let context: SessionContext
        let generation: UUID
    }

    // MARK: - Private Properties

    private var isSceneActive: Bool { scenePhase == .active }

    private var hasKeyboardCapability: Bool { controller.sessionKeyboardSender?.isActive == true }

    /// A half-open hinge with the hinge line running across the screen: the top
    /// half shows the Mac and the bottom half becomes a keyboard, like a laptop.
    private var isLaptopPosture: Bool {
        hingeStatus == .partiallyOpen && containerSize.height > containerSize.width
    }

    private var showTouchCursor: Bool { controller.currentPeerPreferences.showTouchCursor }

    private var appliedVideoSize: CGSize {
        if let mode = controller.appliedDisplayConfiguration?.mode, mode.pixelWidth > 0,
            mode.pixelHeight > 0
        {
            return CGSize(width: CGFloat(mode.pixelWidth), height: CGFloat(mode.pixelHeight))
        }

        return CGSize(width: 1920, height: 1080)
    }

    /// The Mac screen as it is drawn on this device, in points.
    private var screenPointSize: CGSize {
        let area = streamAreaSize
        guard area.width > 0, area.height > 0 else { return .zero }

        let width = min(area.width, area.height * appliedAspectRatio)
        return CGSize(width: width, height: width / appliedAspectRatio)
    }

    private var appliedAspectRatio: CGFloat { appliedVideoSize.width / appliedVideoSize.height }

    private var appliedPreferredFPS: Int {
        // Poll at 120 Hz on ProMotion displays (MTKView clamps to 60 on 60 Hz panels)
        // so incoming frames present on the nearest VSync; unchanged frames are skipped.
        let fps = controller.appliedDisplayConfiguration?.frameRate.rawValue ?? 60
        return max(120, fps)
    }

    private var streamArea: some View {
        ZStack {
            Color.black

            if let pipeline = controller.sessionVideoPipeline, pipeline.isActive {
                MetalPreviewView(
                    renderer: pipeline.renderer, preferredFramesPerSecond: appliedPreferredFPS,
                    touchSender: isSceneActive ? controller.sessionTouchSender : nil,
                    videoSize: appliedVideoSize,
                    onActiveTouchesChanged: { touches in
                        if activeTouchLocations != touches { activeTouchLocations = touches }
                    },
                    onPencilToolModeChanged: { mode in
                        if pencilToolMode != mode { pencilToolMode = mode }
                    }
                ).id(
                    RemotePreviewIdentity(
                        context: pipeline.context, generation: touchViewGeneration)
                ).aspectRatio(appliedAspectRatio, contentMode: .fit).overlay {
                    if showTouchCursor { TouchCursorOverlay(touches: activeTouchLocations) }
                }.accessibilityElement(children: .ignore).accessibilityLabel("Mac screen")
            } else {
                VStack(spacing: 14) {
//                    NearlingView(mood: .waiting, size: 96)

                    ProgressView().controlSize(.regular).tint(.white)

                    Text("Preparing your workspace...").font(.callout).fontDesign(.rounded)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
        }.overlay(alignment: .topLeading) {
            if showStatsOverlay, let stats = controller.sessionStatsCollector, stats.isActive {
                GeometryReader { proxy in
                    StatsOverlayView(stats: stats).padding(14).padding(
                        .top, statsOverlayTopInset(containerWidth: proxy.size.width))
                }
            }
        }.overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                if showTrackpadOverlay, !isLaptopPosture {
                    TrackpadSurface(
                        cursor: trackpadCursor,
                        sender: isSceneActive ? controller.sessionTouchSender : nil,
                        screenSize: screenPointSize
                    ).frame(maxWidth: 420).frame(height: 210).padding(.horizontal, 8)
                        .padding(.bottom, 8).transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if showOnScreenKeyboard, !isLaptopPosture, isSceneActive,
                    let sender = controller.sessionKeyboardSender,
                    sender.isActive
                {
                    let owner = onScreenKeyboardGeneration

                    OverlayKeyboardContainer(sender: sender, owner: owner).frame(
                        maxWidth: .infinity
                    )
                    .id(RemotePreviewIdentity(context: sender.context, generation: owner)).padding(
                        8
                    )
                    .glassEffect(
                        .regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                    .padding(.horizontal, 8).padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if modifierBarMode == .overlay && showOverlayModifierBar && !isLaptopPosture {
                    ModifierRow(
                        sender: isSceneActive ? controller.sessionKeyboardSender : nil,
                        touchSender: isSceneActive ? controller.sessionTouchSender : nil,
                        enabled: isSceneActive && hasKeyboardCapability,
                        isKeyboardShown: showOnScreenKeyboard, isOverlay: true,
                        resetToken: modifierRowResetToken,
                        onToggleKeyboard: toggleOnScreenKeyboard
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }.overlay {
            GeometryReader { proxy in
                let offset = toolbarOffset(in: proxy.size)
                SessionToolbar(
                    isCollapsed: $isToolbarCollapsed,
                    edge: toolbarEdge,
                    pencilToolMode: pencilToolMode,
                    hasTouchPermission: isSceneActive
                        && controller.sessionTouchSender?.isActive == true,
                    hasKeyboardPermission: isSceneActive && hasKeyboardCapability,
                    showsUnlock: controller.canOfferMacUnlock,
                    isUnlocking: controller.macUnlockPhase != .idle,
                    isKeyboardShown: showOnScreenKeyboard,
                    showsModifierBarToggle: modifierBarMode == .overlay,
                    isModifierBarShown: showOverlayModifierBar,
                    isStatsShown: showStatsOverlay,
                    showsTrackpadToggle: !isLaptopPosture, isTrackpadShown: showTrackpadOverlay,
                    onDisconnect: disconnectSession,
                    onToggleKeyboard: toggleOnScreenKeyboard,
                    onToggleModifierBar: toggleOverlayModifierBar,
                    onToggleDock: toggleRemoteDock,
                    onOpenLaunchpad: openRemoteLaunchpad,
                    onCenterCursor: centerRemoteCursor,
                    onUnlock: { controller.requestMacUnlock() },
                    onOpenSettings: { showSettingsSheet = true },
                    onToggleStats: { showStatsOverlay.toggle() },
                    onToggleTrackpad: toggleTrackpadOverlay
                )
                .onGeometryChange(for: CGSize.self) {
                    $0.size
                } action: { newSize in
                    if newSize.width > 0 && newSize.height > 0 { toolbarSize = newSize }
                }
                .highPriorityGesture(
                    DragGesture(minimumDistance: 10, coordinateSpace: .named("streamToolbarArea"))
                        .onChanged { value in toolbarDragOffset = value.translation }
                        .onEnded { value in
                            let center = toolbarCenter(in: proxy.size)
                            snapToolbar(
                                from: CGPoint(
                                    x: center.x + value.predictedEndTranslation.width,
                                    y: center.y + value.predictedEndTranslation.height),
                                in: proxy.size)
                        }
                )
                .offset(
                    x: offset.width + toolbarDragOffset.width,
                    y: offset.height + toolbarDragOffset.height
                )
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: toolbarAlignment)
            }.coordinateSpace(name: "streamToolbarArea")
        }
        .animation(.spring(duration: 0.3, bounce: 0.15), value: showOnScreenKeyboard)
        .animation(.spring(duration: 0.3, bounce: 0.15), value: showOverlayModifierBar)
        .animation(.spring(duration: 0.3, bounce: 0.15), value: showTrackpadOverlay)
        .alert(
            "Couldn't unlock your Mac",
            isPresented: Binding(
                get: { controller.macUnlockMessage != nil },
                set: { isPresented in if !isPresented { controller.macUnlockMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(controller.macUnlockMessage ?? "")
        }
    }

    // MARK: - Private Methods

    private func toggleOverlayModifierBar() {
        withAnimation(.spring(duration: 0.3, bounce: 0.15)) {
            showOverlayModifierBar.toggle()
        }
    }

    private func toggleRemoteDock() {
        guard let sender = controller.sessionKeyboardSender, sender.isActive, isSceneActive else {
            return
        }
        // macOS Toggle Dock shortcut: Option + Command + D
        sender.tapShortcut(modifiers: 0x04 | 0x08, keys: [0x07])
    }

    private func openRemoteLaunchpad() {
        guard let sender = controller.sessionKeyboardSender, sender.isActive, isSceneActive else {
            return
        }
        // F4 (Fn up) -> Consumer 0x02A0 (AC Desktop Show All Applications / Launchpad)
        sender.tapShortcut(keys: [0x3D])
    }

    private func centerRemoteCursor() {
        guard let sender = controller.sessionTouchSender, sender.isActive, isSceneActive else {
            return
        }

        let center = TouchInput.maxCoordinate / 2
        let bottom = TouchInput.maxCoordinate
        let glideSteps = 6

        cursorMoveTask?.cancel()
        sender.sendMouse(MouseInput(flags: [], x: center, y: center, scrollX: 0, scrollY: 0))

        cursorMoveTask = Task { @MainActor in
            for step in 1...glideSteps {
                do { try await Task.sleep(for: .milliseconds(15)) } catch { return }
                guard sender.isActive, isSceneActive else { return }
                let y = center + UInt16(Int(bottom - center) * step / glideSteps)
                sender.sendMouse(MouseInput(flags: [], x: center, y: y, scrollX: 0, scrollY: 0))
            }

            // macOS requires ~350 ms of sustained downward push against the bottom bezel
            // to migrate/reveal the Dock on a secondary display.
            for _ in 0..<10 {
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                guard sender.isActive, isSceneActive else { return }
                sender.sendMouse(
                    MouseInput(flags: [], x: center, y: bottom - 80, scrollX: 0, scrollY: 0))
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                guard sender.isActive, isSceneActive else { return }
                sender.sendMouse(
                    MouseInput(flags: [], x: center, y: bottom, scrollX: 0, scrollY: 0))
            }

            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard sender.isActive, isSceneActive else { return }
            sender.sendMouse(MouseInput(flags: [], x: center, y: center, scrollX: 0, scrollY: 0))
        }
    }

    private func toggleTrackpadOverlay() {
        guard controller.sessionTouchSender?.isActive == true, isSceneActive else { return }

        showTrackpadOverlay.toggle()
    }

    private func toggleOnScreenKeyboard() {
        guard let sender = controller.sessionKeyboardSender, sender.isActive, isSceneActive else {
            return
        }

        if showOnScreenKeyboard {
            sender.invalidateVirtualKeyboard()
            showOnScreenKeyboard = false
            onScreenKeyboardGeneration = UUID()
        } else {
            onScreenKeyboardGeneration = UUID()
            sender.activateVirtualKeyboard(onScreenKeyboardGeneration)
            showOnScreenKeyboard = true
        }
    }

    private var laptopKeyboardDeck: some View {
        VStack(spacing: 8) {
            ModifierRow(
                sender: isSceneActive ? controller.sessionKeyboardSender : nil,
                touchSender: isSceneActive ? controller.sessionTouchSender : nil,
                enabled: isSceneActive && hasKeyboardCapability,
                isKeyboardShown: showOnScreenKeyboard, isOverlay: false,
                resetToken: modifierRowResetToken, onToggleKeyboard: toggleOnScreenKeyboard)

            if showOnScreenKeyboard, isSceneActive, let sender = controller.sessionKeyboardSender,
                sender.isActive
            {
                let owner = onScreenKeyboardGeneration

                OverlayKeyboardContainer(sender: sender, owner: owner).frame(maxWidth: .infinity)
                    .id(RemotePreviewIdentity(context: sender.context, generation: owner))
                    .padding(8).glassEffect(
                        .regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    ).padding(.horizontal, 8).layoutPriority(1)
            }

            // Only fills what the keyboard leaves free, so the keys keep their size.
            TrackpadSurface(
                cursor: trackpadCursor, sender: isSceneActive ? controller.sessionTouchSender : nil,
                screenSize: screenPointSize
            ).frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).padding(.horizontal, 16)
                .padding(.bottom, 16)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(white: 0.08).ignoresSafeArea(edges: .bottom))
    }

    /// Opens the on-screen keyboard while the device is folded like a laptop and
    /// puts it back the way it was once the device is unfolded.
    private func syncLaptopKeyboard() {
        if isLaptopPosture {
            guard !showOnScreenKeyboard else { return }
            toggleOnScreenKeyboard()
            keyboardOpenedByLaptopPosture = showOnScreenKeyboard
        } else if keyboardOpenedByLaptopPosture {
            keyboardOpenedByLaptopPosture = false
            if showOnScreenKeyboard { toggleOnScreenKeyboard() }
        }
    }

    /// The toolbar and the stats overlay can share the top edge, so the stats
    /// drop below the toolbar when they would otherwise sit under it.
    private func statsOverlayTopInset(containerWidth: CGFloat) -> CGFloat {
        let statsWidth: CGFloat = 240
        let margin: CGFloat = 14
        let collides: Bool
        switch toolbarEdge {
        case .leading, .top: collides = true
        case .trailing:
            collides = toolbarSize.width + statsWidth + margin * 3 > containerWidth
        case .bottom: collides = false
        }
        return collides ? toolbarSize.height + margin : 0
    }

    private var toolbarAlignment: Alignment {
        switch toolbarEdge {
        case .leading, .top: return .topLeading
        case .trailing: return .topTrailing
        case .bottom: return .bottomLeading
        }
    }

    private func toolbarOffset(in size: CGSize) -> CGSize {
        let margin: CGFloat = 14
        let t = min(max(toolbarFraction, 0), 1)
        let travelX = max(0, size.width - margin * 2 - toolbarSize.width)
        let travelY = max(0, size.height - margin * 2 - 44)

        switch toolbarEdge {
        case .leading, .trailing:
            return CGSize(width: 0, height: t * travelY)
        case .top, .bottom:
            return CGSize(width: t * travelX, height: 0)
        }
    }

    private func toolbarCenter(in size: CGSize) -> CGPoint {
        let margin: CGFloat = 14
        let halfW = toolbarSize.width / 2
        let halfH: CGFloat = 22
        let offset = toolbarOffset(in: size)

        switch toolbarEdge {
        case .leading:
            return CGPoint(x: margin + halfW, y: margin + halfH + offset.height)
        case .trailing:
            return CGPoint(x: size.width - margin - halfW, y: margin + halfH + offset.height)
        case .top:
            return CGPoint(x: margin + halfW + offset.width, y: margin + halfH)
        case .bottom:
            return CGPoint(x: margin + halfW + offset.width, y: size.height - margin - halfH)
        }
    }

    private func snapToolbar(from point: CGPoint, in size: CGSize) {
        let margin: CGFloat = 14
        let halfW = toolbarSize.width / 2
        let halfH = toolbarSize.height / 2
        let minX = min(size.width / 2, margin + halfW)
        let maxX = max(size.width / 2, size.width - margin - halfW)
        let minY = min(size.height / 2, margin + halfH)
        let maxY = max(size.height / 2, size.height - margin - halfH)

        let clampedX = min(max(point.x, minX), maxX)
        let clampedY = min(max(point.y, minY), maxY)

        let distances: [(ToolbarEdge, CGFloat)] = [
            (.leading, clampedX - minX),
            (.trailing, maxX - clampedX),
            (.top, clampedY - minY),
            (.bottom, maxY - clampedY),
        ]
        let nearest = distances.min(by: { $0.1 < $1.1 })?.0 ?? .trailing

        let fraction: CGFloat
        switch nearest {
        case .leading, .trailing:
            fraction = maxY > minY ? (clampedY - minY) / (maxY - minY) : 0
        case .top, .bottom:
            fraction = maxX > minX ? (clampedX - minX) / (maxX - minX) : 0
        }

        withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
            toolbarEdge = nearest
            toolbarFraction = min(max(fraction, 0), 1)
            toolbarDragOffset = .zero
        }
    }

    private func disconnectSession() {
        cursorMoveTask?.cancel()
        cursorMoveTask = nil
        controller.releaseRemoteTouches()
        controller.releaseRemoteKeys()
        controller.releaseRemoteGamepads()
        showOnScreenKeyboard = false
        showOverlayModifierBar = false
        activeTouchLocations = []
        pencilToolMode = nil
        modifierRowResetToken = UUID()
        controller.endAuthorizedSession()
        controller.stopTrustedConnection()
    }

    // MARK: - Properties

    @Bindable var controller: ClientController

    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("showStatsOverlay") private var showStatsOverlay = false
    @AppStorage("neara.modifierBarMode") private var modifierBarModeRaw = ModifierBarMode.fixed
        .rawValue

    private var modifierBarMode: ModifierBarMode {
        ModifierBarMode(rawValue: modifierBarModeRaw) ?? .fixed
    }

    private var modifierBarModeBinding: Binding<ModifierBarMode> {
        Binding(
            get: { modifierBarMode },
            set: { newMode in
                modifierBarModeRaw = newMode.rawValue
                if newMode == .overlay { showOverlayModifierBar = false }
            })
    }

    @State private var isToolbarCollapsed = false
    @State private var toolbarEdge: ToolbarEdge = .trailing
    @State private var toolbarFraction: CGFloat = 0
    @State private var toolbarSize = CGSize(width: 240, height: 44)
    @State private var toolbarDragOffset: CGSize = .zero
    @State private var showSettingsSheet = false
    @State private var hingeStatus: UIHinge.Status?
    @State private var showTrackpadOverlay = false
    @State private var trackpadCursor = TrackpadCursor()
    @State private var streamAreaSize = CGSize.zero
    @State private var containerSize = CGSize.zero
    @State private var keyboardOpenedByLaptopPosture = false
    @State private var showOnScreenKeyboard = false
    @State private var showOverlayModifierBar = false
    @State private var touchViewGeneration = UUID()
    @State private var keyboardViewGeneration = UUID()
    @State private var onScreenKeyboardGeneration = UUID()
    @State private var modifierRowResetToken = UUID()
    @State private var activeTouchLocations: [TouchCursorPoint] = []
    @State private var pencilToolMode: PencilToolMode? = nil
    @State private var cursorMoveTask: Task<Void, Never>?

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            streamArea.frame(maxWidth: .infinity, maxHeight: .infinity).onGeometryChange(
                for: CGSize.self
            ) { proxy in
                proxy.size
            } action: { newSize in
                streamAreaSize = newSize
                controller.updateRendererViewSize(newSize)
            }

            if isLaptopPosture {
                laptopKeyboardDeck.frame(height: containerSize.height / 2)
            } else if modifierBarMode == .fixed {
                ModifierRow(
                    sender: isSceneActive ? controller.sessionKeyboardSender : nil,
                    touchSender: isSceneActive ? controller.sessionTouchSender : nil,
                    enabled: isSceneActive && hasKeyboardCapability,
                    isKeyboardShown: showOnScreenKeyboard, isOverlay: false,
                    resetToken: modifierRowResetToken, onToggleKeyboard: toggleOnScreenKeyboard)
            }
        }.ignoresSafeArea(edges: modifierBarMode == .overlay ? .all : [.top, .horizontal])
            .onGeometryChange(for: CGSize.self) { $0.size } action: { containerSize = $0 }
            .background(Color.black.ignoresSafeArea())
            .background { HingeObserver(status: $hingeStatus).frame(width: 0, height: 0) }
            .background {
                if let sender = controller.sessionKeyboardSender, sender.isActive {
                    PhysicalKeyboardCaptureView(
                        sender: isSceneActive ? sender : nil,
                        captureRequested: isSceneActive && hasKeyboardCapability
                            && !showSettingsSheet
                    ).id(
                        RemotePreviewIdentity(
                            context: sender.context, generation: keyboardViewGeneration)
                    ).frame(width: 1, height: 1).allowsHitTesting(false).onAppear {
                        NearaLog.app.debug(
                            "KeyCommandResponder appeared: active=\(isSceneActive, privacy: .public) keyboard=\(hasKeyboardCapability, privacy: .public) settingsClosed=\(!showSettingsSheet, privacy: .public)"
                        )
                    }
                }
            }.preferredColorScheme(.dark).statusBarHidden(true).sheet(
                isPresented: $showSettingsSheet
            ) {
                SessionSettingsView(
                    controller: controller, showStatsOverlay: $showStatsOverlay,
                    modifierBarMode: modifierBarModeBinding)
            }
            .onAppear { UIApplication.shared.isIdleTimerDisabled = isSceneActive }.onChange(
                of: scenePhase
            ) { _, phase in
                UIApplication.shared.isIdleTimerDisabled = (phase == .active)

                if phase != .active {
                    cursorMoveTask?.cancel()
                    cursorMoveTask = nil
                    showOnScreenKeyboard = false
                    showOverlayModifierBar = false
                    showTrackpadOverlay = false
                    activeTouchLocations = []
                    pencilToolMode = nil

                    onScreenKeyboardGeneration = UUID()
                    touchViewGeneration = UUID()
                    keyboardViewGeneration = UUID()
                    modifierRowResetToken = UUID()
                }
            }.onChange(of: controller.sessionKeyboardSender?.context) { _, _ in
                cursorMoveTask?.cancel()
                cursorMoveTask = nil
                showOnScreenKeyboard = false
                showOverlayModifierBar = false
                pencilToolMode = nil
                onScreenKeyboardGeneration = UUID()
                keyboardViewGeneration = UUID()
                modifierRowResetToken = UUID()
            }.onChange(of: isLaptopPosture) { _, _ in syncLaptopKeyboard()
            }.onChange(of: hasKeyboardCapability) { _, _ in syncLaptopKeyboard()
            }.onChange(of: scenePhase) { _, _ in syncLaptopKeyboard()
            }.onChange(of: showTouchCursor) { _, enabled in
                if !enabled { activeTouchLocations = [] }
            }.onDisappear {
                cursorMoveTask?.cancel()
                cursorMoveTask = nil
                UIApplication.shared.isIdleTimerDisabled = false
                showOnScreenKeyboard = false
                showOverlayModifierBar = false
                activeTouchLocations = []
                pencilToolMode = nil
                modifierRowResetToken = UUID()
            }
    }
}
