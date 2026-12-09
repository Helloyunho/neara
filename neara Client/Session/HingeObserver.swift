//
//  HingeObserver.swift
//  neara Client
//
//  Created by Helloyunho on 12/9/26.
//

import SwiftUI
import UIKit

/// Reports the device hinge status, or `nil` on hardware without a hinge.
struct HingeObserver: UIViewRepresentable {
    @Binding var status: UIHinge.Status?

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.addInteraction(
            UIHingeInteraction { _, update in
                status = update.hinge?.status
            })
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
