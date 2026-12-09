//
//  TouchCoordinateMapper.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import CoreGraphics

enum TouchCoordinateMapper {

    private static func isValidSize(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    private static func isValidPoint(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite
    }

    static func videoRect(in bounds: CGRect, videoSize: CGSize) -> CGRect? {
        guard isValidSize(bounds.size), isValidSize(videoSize), isValidPoint(bounds.origin) else {
            return nil
        }

        let s = min(bounds.width / videoSize.width, bounds.height / videoSize.height)

        let displayedSize = CGSize(width: videoSize.width * s, height: videoSize.height * s)
        let originPoint = CGPoint(
            x: (bounds.width - displayedSize.width) / 2,
            y: (bounds.height - displayedSize.height) / 2)

        return CGRect(origin: originPoint, size: displayedSize)
    }

    static func normalize(_ position: CGPoint, in videoRect: CGRect) -> (x: UInt16, y: UInt16)? {
        guard isValidSize(videoRect.size), isValidPoint(videoRect.origin), isValidPoint(position)
        else { return nil }

        let x = max(min((position.x - videoRect.minX) / videoRect.width, 1), 0)
        let y = max(min((position.y - videoRect.minY) / videoRect.height, 1), 0)

        return (x: UInt16((x * 32767).rounded()), y: UInt16((y * 32767).rounded()))
    }
}
