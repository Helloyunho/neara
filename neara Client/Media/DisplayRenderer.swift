//
//  DisplayRenderer.swift
//  neara
//
//  Created by Helloyunho on 11/29/26.
//

import MetalKit
import os

nonisolated let metalDevice = MTLCreateSystemDefaultDevice()!

nonisolated enum CapturedFrameTextures {
    case bgra(cvTexture: CVMetalTexture, texture: any MTLTexture)
    case nv12(
        cvTextureY: CVMetalTexture, textureY: any MTLTexture, cvTextureCbCr: CVMetalTexture,
        textureCbCr: any MTLTexture, isFullRange: Bool, isHDR: Bool)
}

nonisolated struct CapturedFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
    let textures: CapturedFrameTextures
    let hostTimestamp: UInt64?

    init(pixelBuffer: CVPixelBuffer, textures: CapturedFrameTextures, hostTimestamp: UInt64? = nil)
    {
        self.pixelBuffer = pixelBuffer
        self.textures = textures
        self.hostTimestamp = hostTimestamp
    }
}

nonisolated final class DisplayRenderer: NSObject, @MainActor MTKViewDelegate, @unchecked Sendable {
    // MARK: - Private Properties

    private let frameLock = NSLock()

    /// Only the newest decoded frame waits to be drawn: an older one
    /// is replaced, never queued, so the screen never shows stale video.
    private var pendingFrame: CapturedFrame?
    private var displayedFrame: CapturedFrame?
    private var needsRedraw = true
    private var drawScheduled = false

    /// The view this renderer draws into. Main thread only.
    @MainActor private weak var attachedView: MTKView?

    private var lastPixelWidth = 0
    private var lastPixelHeight = 0
    private var _skippedFrameCount: UInt64 = 0

    // MARK: - Private Methods

    private func hasPendingDraw() -> Bool {
        frameLock.lock()
        defer { frameLock.unlock() }

        return needsRedraw || pendingFrame != nil
    }

    /// Draws on the main thread as soon as possible instead of waiting
    /// for the next display-timer tick. Requests made while one is
    /// already scheduled fold into it.
    private func scheduleDraw() {
        frameLock.lock()
        let alreadyScheduled = drawScheduled
        drawScheduled = true
        frameLock.unlock()

        guard !alreadyScheduled else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            self.frameLock.lock()
            self.drawScheduled = false
            self.frameLock.unlock()

            self.attachedView?.draw()
        }
    }

    private func takeFrameForDrawing() -> (frame: CapturedFrame?, isNewFrame: Bool) {
        frameLock.lock()
        defer { frameLock.unlock() }

        needsRedraw = false

        if let next = pendingFrame {
            pendingFrame = nil
            displayedFrame = next
            return (next, true)
        }

        return (displayedFrame, false)
    }

    // MARK: - Properties

    let commandQueue = metalDevice.makeCommandQueue()
    let bgraPipelineState: any MTLRenderPipelineState
    let nv12FullPipelineState: any MTLRenderPipelineState
    let nv12VideoPipelineState: any MTLRenderPipelineState
    let nv12HDRFullPipelineState: any MTLRenderPipelineState
    let nv12HDRVideoPipelineState: any MTLRenderPipelineState

    var textureCache: CVMetalTextureCache?
    var onFramePresented: ((UInt64) -> Void)?

    var skippedFrameCount: UInt64 {
        frameLock.lock()
        defer { frameLock.unlock() }

        return _skippedFrameCount
    }

    // MARK: - Initialization

    override init() {
        let library = metalDevice.makeDefaultLibrary()

        func makePipeline(fragmentName: String, pixelFormat: MTLPixelFormat)
            -> any MTLRenderPipelineState
        {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library?.makeFunction(name: "displayVertex")
            descriptor.fragmentFunction = library?.makeFunction(name: fragmentName)
            descriptor.colorAttachments[0].pixelFormat = pixelFormat
            return try! metalDevice.makeRenderPipelineState(descriptor: descriptor)
        }

        bgraPipelineState = makePipeline(fragmentName: "displayFragment", pixelFormat: .bgra8Unorm)
        nv12FullPipelineState = makePipeline(
            fragmentName: "displayFragmentNV12Full", pixelFormat: .bgra8Unorm)
        nv12VideoPipelineState = makePipeline(
            fragmentName: "displayFragmentNV12Video", pixelFormat: .bgra8Unorm)
        nv12HDRFullPipelineState = makePipeline(
            fragmentName: "displayFragmentNV12BT2020Full", pixelFormat: .bgr10a2Unorm)
        nv12HDRVideoPipelineState = makePipeline(
            fragmentName: "displayFragmentNV12BT2020Video", pixelFormat: .bgr10a2Unorm)

        let status = CVMetalTextureCacheCreate(nil, nil, metalDevice, nil, &textureCache)

        if status != 0 {
            NearaLog.video.error("CVMetalTextureCacheCreate failed: \(status, privacy: .public)")
        }
        super.init()
    }

    // MARK: - Methods

    /// Makes `view` draw only when this renderer asks it to: on each
    /// new frame and on resize. Call on the main thread.
    @MainActor func attach(to view: MTKView) {
        attachedView = view
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.delegate = self
        scheduleDraw()
    }

    @MainActor func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        frameLock.lock()
        needsRedraw = true
        frameLock.unlock()

        scheduleDraw()
    }

    @MainActor func draw(in view: MTKView) {
        guard hasPendingDraw() else { return }

        let drawResult = takeFrameForDrawing()
        let useHDR: Bool
        if case .nv12(_, _, _, _, _, let isHDR) = drawResult.frame?.textures {
            useHDR = isHDR
        } else {
            useHDR = false
        }

        let targetPixelFormat: MTLPixelFormat = useHDR ? .bgr10a2Unorm : .bgra8Unorm
        if view.colorPixelFormat != targetPixelFormat {
            view.colorPixelFormat = targetPixelFormat
            if let metalLayer = view.layer as? CAMetalLayer {
                metalLayer.wantsExtendedDynamicRangeContent = useHDR
                metalLayer.colorspace =
                    useHDR
                    ? CGColorSpace(name: CGColorSpace.itur_2100_PQ)
                    : CGColorSpace(name: CGColorSpace.sRGB)
            }
        }

        guard let drawable = view.currentDrawable,
            let renderPass = view.currentRenderPassDescriptor,
            let commandBuffer = commandQueue?.makeCommandBuffer()
        else { return }

        renderPass.colorAttachments[0].loadAction = .clear
        renderPass.colorAttachments[0].storeAction = .store
        renderPass.colorAttachments[0].clearColor = MTLClearColorMake(0.025, 0.025, 0.035, 1)

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPass) else {
            return
        }

        if let frame = drawResult.frame {
            switch frame.textures {
            case .bgra(_, let texture):
                encoder.setRenderPipelineState(bgraPipelineState)
                encoder.setFragmentTexture(texture, index: 0)

            case .nv12(_, let textureY, _, let textureCbCr, let isFullRange, let isHDR):
                let pipeline: any MTLRenderPipelineState
                if isHDR {
                    pipeline = isFullRange ? nv12HDRFullPipelineState : nv12HDRVideoPipelineState
                } else {
                    pipeline = isFullRange ? nv12FullPipelineState : nv12VideoPipelineState
                }
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentTexture(textureY, index: 0)
                encoder.setFragmentTexture(textureCbCr, index: 1)
            }

            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            // The textures borrow the decoded pixel buffer. Hold the frame
            // until the GPU is done reading it, or the decoder may reuse
            // the buffer mid-draw.
            commandBuffer.addCompletedHandler { [frame] _ in _ = frame }
        }

        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()

        if drawResult.isNewFrame, let hostTimestamp = drawResult.frame?.hostTimestamp {
            onFramePresented?(hostTimestamp)
        }
    }

    func updateFrame(_ frame: CapturedFrame) {
        frameLock.lock()
        if pendingFrame != nil { _skippedFrameCount &+= 1 }
        pendingFrame = frame
        frameLock.unlock()

        scheduleDraw()
    }

    func clearFrame() {
        frameLock.lock()
        pendingFrame = nil
        displayedFrame = nil
        needsRedraw = true
        lastPixelWidth = 0
        lastPixelHeight = 0
        frameLock.unlock()

        scheduleDraw()
    }

    func updatePixelBuffer(_ pixelBuffer: CVPixelBuffer, hostTimestamp: UInt64? = nil) {
        guard let textureCache else { return }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)

        frameLock.lock()
        let sizeChanged =
            lastPixelWidth != 0 && (lastPixelWidth != width || lastPixelHeight != height)
        lastPixelWidth = width
        lastPixelHeight = height
        frameLock.unlock()

        if sizeChanged { CVMetalTextureCacheFlush(textureCache, 0) }

        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)

        switch pixelFormat {
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelFormatType_422YpCbCr10BiPlanarFullRange,
            kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange:
            let is10Bit =
                pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
                || pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                || pixelFormat == kCVPixelFormatType_422YpCbCr10BiPlanarFullRange
                || pixelFormat == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
            let isFullRange =
                pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                || pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
                || pixelFormat == kCVPixelFormatType_422YpCbCr10BiPlanarFullRange
            let yPixelFormat: MTLPixelFormat = is10Bit ? .r16Unorm : .r8Unorm
            let cbcrPixelFormat: MTLPixelFormat = is10Bit ? .rg16Unorm : .rg8Unorm

            let yWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let yHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            let cbcrWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 1)
            let cbcrHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)

            var cvTextureY: CVMetalTexture?
            let yStatus = CVMetalTextureCacheCreateTextureFromImage(
                nil, textureCache, pixelBuffer, nil, yPixelFormat, yWidth, yHeight, 0, &cvTextureY)

            var cvTextureCbCr: CVMetalTexture?
            let cbcrStatus = CVMetalTextureCacheCreateTextureFromImage(
                nil, textureCache, pixelBuffer, nil, cbcrPixelFormat, cbcrWidth, cbcrHeight, 1,
                &cvTextureCbCr)

            guard yStatus == 0, cbcrStatus == 0, let cvTextureY, let cvTextureCbCr,
                let textureY = CVMetalTextureGetTexture(cvTextureY),
                let textureCbCr = CVMetalTextureGetTexture(cvTextureCbCr)
            else {
                NearaLog.video.error(
                    "CVMetalTextureCacheCreateTextureFromImage YCbCr failed: y=\(yStatus, privacy: .public) cbcr=\(cbcrStatus, privacy: .public)"
                )
                return
            }

            let transfer =
                CVBufferCopyAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, nil)
                as? String
            let isHDR =
                is10Bit
                && transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)

            updateFrame(
                .init(
                    pixelBuffer: pixelBuffer,
                    textures: .nv12(
                        cvTextureY: cvTextureY, textureY: textureY, cvTextureCbCr: cvTextureCbCr,
                        textureCbCr: textureCbCr, isFullRange: isFullRange, isHDR: isHDR),
                    hostTimestamp: hostTimestamp))

        case kCVPixelFormatType_32BGRA:
            var cvTexture: CVMetalTexture?

            let status = CVMetalTextureCacheCreateTextureFromImage(
                nil, textureCache, pixelBuffer, nil, .bgra8Unorm, width, height, 0, &cvTexture)

            if status != 0 {
                NearaLog.video.error(
                    "CVMetalTextureCacheCreateTextureFromImage failed: \(status, privacy: .public)")
            }

            if let cvTexture, let texture = CVMetalTextureGetTexture(cvTexture) {
                updateFrame(
                    .init(
                        pixelBuffer: pixelBuffer,
                        textures: .bgra(cvTexture: cvTexture, texture: texture),
                        hostTimestamp: hostTimestamp))
            }

        default:
            NearaLog.video.error(
                "Unsupported decoded pixel format: \(pixelFormat, privacy: .public)")
        }
    }
}
