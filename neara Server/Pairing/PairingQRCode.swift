//
//  PairingQRCode.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

enum PairingQRCode {
    static func generate(from string: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()

        filter.message = Data(string.utf8)
        filter.correctionLevel = "L"

        guard let output = filter.outputImage else { return nil }

        // Add a four-module white quiet zone.
        let extent = output.extent.insetBy(dx: -4, dy: -4)

        let background = CIImage(color: .white).cropped(to: extent)

        let padded = output.composited(over: background).cropped(to: extent)

        // Enlarge using an integer scaling factor.
        let scaled = padded.transformed(by: CGAffineTransform(scaleX: 8, y: 8))

        let context = CIContext()

        return context.createCGImage(scaled, from: scaled.extent)
    }
}
