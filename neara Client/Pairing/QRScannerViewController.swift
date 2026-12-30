//
//  QRScannerViewController.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import AVFoundation
import UIKit
import os

enum QRScannerViewError: Error {
    case failedToOpenCamera
    case unableToConfigure
    case unsupportedQR
}

final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {

    // MARK: - Private Properties

    private let session = AVCaptureSession()

    private let captureQueue = DispatchQueue(label: "neara.camera.capture", qos: .userInitiated)

    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var hasScanned = false
    private var isDisappearing = false

    // MARK: - Lifecycle

    deinit {
        let session = session
        captureQueue.async { if session.isRunning { session.stopRunning() } }
    }

    // MARK: - Private Methods

    private func configureSession() throws -> AVCaptureDevice {
        session.beginConfiguration()

        defer { session.commitConfiguration() }

        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }

        guard
            let camera = AVCaptureDevice.default(
                .builtInWideAngleCamera, for: .video, position: .back)
        else { throw QRScannerViewError.failedToOpenCamera }
        let input = try AVCaptureDeviceInput(device: camera)
        let output = AVCaptureMetadataOutput()

        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw QRScannerViewError.unableToConfigure
        }

        session.addInput(input)
        session.addOutput(output)

        output.setMetadataObjectsDelegate(self, queue: .main)

        guard output.availableMetadataObjectTypes.contains(.qr) else {
            throw QRScannerViewError.unsupportedQR
        }

        output.metadataObjectTypes = [.qr]

        return camera
    }

    private func startCapture() {
        captureQueue.async { [weak self] in
            guard let self else { return }

            do {
                let camera = try self.configureSession()

                self.session.startRunning()

                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    guard !self.isDisappearing else {
                        self.stopCapture()
                        return
                    }
                    self.setupPreview(camera: camera)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.onError?(error) }
            }
        }
    }

    private func setupPreview(camera: AVCaptureDevice) {
        let layer = AVCaptureVideoPreviewLayer(session: session)

        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds

        view.layer.insertSublayer(layer, at: 0)

        previewLayer = layer

        let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: layer)

        rotationCoordinator = coordinator

        rotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]
        ) { [weak layer] coordinator, _ in

            let angle = coordinator.videoRotationAngleForHorizonLevelPreview

            guard let connection = layer?.connection,
                connection.isVideoRotationAngleSupported(angle)
            else { return }

            connection.videoRotationAngle = angle
        }
    }

    // MARK: - Properties

    var onScan: ((String) -> Void)?
    var onError: ((Error) -> Void)?

    // MARK: - Methods

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .black

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: startCapture()

        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, granted, !self.isDisappearing else { return }
                    self.startCapture()
                }
            }

        default: break
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !hasScanned else { return }

        NearaLog.pairing.debug("QR: detected objects: \(metadataObjects.count, privacy: .public)")

        for object in metadataObjects {
            guard let code = object as? AVMetadataMachineReadableCodeObject, code.type == .qr,
                let value = code.stringValue
            else { continue }

            NearaLog.pairing.debug("QR: decoded bytes: \(value.utf8.count, privacy: .public)")

            NearaLog.pairing.debug(
                "QR: is invitation=\(value.hasPrefix("neara:invite:v1:"), privacy: .public)")

            guard value.hasPrefix("neara:pair:v1:") || value.hasPrefix("neara:invite:v1:") else {
                continue
            }

            hasScanned = true
            onScan?(value)
            return
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        isDisappearing = false
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        isDisappearing = true
        rotationObservation?.invalidate()
        rotationObservation = nil
        rotationCoordinator = nil
        previewLayer?.removeFromSuperlayer()
        previewLayer = nil
        stopCapture()
    }

    func stopCapture() {
        captureQueue.async { [session] in if session.isRunning { session.stopRunning() } }
    }
}
