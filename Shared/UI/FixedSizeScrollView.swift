//
//  FixedSizeScrollView.swift
//  neara
//
//  Created by Helloyunho on 12/9/26.
//

import SwiftUI

struct FixedSizeScrollView: ViewModifier {
    let axis: Axis.Set
    let showsIndicators: Bool

    init(axis: Axis.Set, showsIndicators: Bool = true) {
        self.axis = axis
        self.showsIndicators = showsIndicators
    }

    func body(content: Content) -> some View {
        ViewThatFits(in: axis) {
            content
            ScrollView(axis, showsIndicators: showsIndicators) { content }
        }
    }
}

extension View {
    func fixedSizeScrollView(_ axis: Axis.Set = .vertical, showsIndicators: Bool = true)
        -> some View
    { modifier(FixedSizeScrollView(axis: axis, showsIndicators: showsIndicators)) }
}
