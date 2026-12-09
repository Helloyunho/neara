//
//  TouchCursorOverlay.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import CoreGraphics
import SwiftUI

struct TouchCursorPoint: Equatable, Identifiable {
    let id: UInt8
    let position: CGPoint
}

struct TouchCursorOverlay: View {
    let touches: [TouchCursorPoint]

    var body: some View {
        ZStack {
            ForEach(touches) { touch in
                Circle().fill(Color.white.opacity(0.35)).overlay(
                    Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5)
                ).shadow(color: .black.opacity(0.35), radius: 2, y: 1).frame(width: 22, height: 22)
                    .position(touch.position)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
