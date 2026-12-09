import MetalKit
import SwiftUI

typealias PlatformViewRepresentable = UIViewRepresentable

struct MetalPreviewView: PlatformViewRepresentable {
    // MARK: - Private Methods

    private func makeMetalView() -> MTKView {
        let view = TouchMetalView(frame: .zero, device: metalDevice)

        view.isMultipleTouchEnabled = true
        view.videoSize = videoSize
        view.configureTouchTracking()

        configureTouchAdmission(view)

        view.colorPixelFormat = .bgra8Unorm
        if let metalLayer = view.layer as? CAMetalLayer {
            metalLayer.maximumDrawableCount = 2
        }
        view.preferredFramesPerSecond = preferredFramesPerSecond
        renderer.attach(to: view)

        return view
    }

    private func configureTouchAdmission(_ view: TouchMetalView) {
        let sender = touchSender
        view.isUserInteractionEnabled = sender?.isActive == true
        view.onActiveTouchesChanged = onActiveTouchesChanged
        view.onNormalizedContactsChanged = { [weak sender] contacts in
            guard let sender, sender.isActive else { return }
            sender.send(contacts)
        }
        view.onStylusInputs = { [weak sender] inputs in
            guard let sender, sender.isActive else { return }
            sender.sendStylusBatch(inputs)
        }
        view.onPencilToolModeChanged = onPencilToolModeChanged
        view.onMouseInputs = { [weak sender] inputs in
            guard let sender, sender.isActive else { return }
            sender.sendMouseBatch(inputs)
        }
    }

    // MARK: - Properties

    let renderer: DisplayRenderer

    var preferredFramesPerSecond: Int = 60
    var touchSender: SessionTouchSender? = nil
    var videoSize: CGSize = CGSize(width: 1920, height: 1080)
    var onActiveTouchesChanged: (([TouchCursorPoint]) -> Void)? = nil
    var onPencilToolModeChanged: ((PencilToolMode?) -> Void)? = nil

    // MARK: - Methods

    static func dismantleUIView(_ uiView: MTKView, coordinator: ()) {
        guard let view = uiView as? TouchMetalView else { return }

        view.onActiveTouchesChanged = nil
        view.cancelTouchTracking()

        view.onNormalizedContactsChanged = nil
        view.onStylusInputs = nil
        view.onPencilToolModeChanged = nil
        view.onMouseInputs = nil
        view.resetTouchTracking()

        view.isUserInteractionEnabled = false
        view.delegate = nil
    }

    func makeUIView(context: Context) -> MTKView { makeMetalView() }

    func updateUIView(_ uiView: MTKView, context: Context) {
        guard let view = uiView as? TouchMetalView else { return }

        if view.preferredFramesPerSecond != preferredFramesPerSecond {
            view.preferredFramesPerSecond = preferredFramesPerSecond
        }

        if view.videoSize != videoSize { view.videoSize = videoSize }

        configureTouchAdmission(view)
    }
}
