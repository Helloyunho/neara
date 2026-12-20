//
//  neara_ClientApp.swift
//  neara Client
//
//  Created by Helloyunho on 11/29/26.
//

import SwiftUI
import UIKit

@main @MainActor struct neara_ClientApp: App {

    @State private var controller = ClientController.shared

    private static func configureNavigationBarAppearance() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()

        if let largeDescriptor = UIFontDescriptor.preferredFontDescriptor(
            withTextStyle: .largeTitle
        ).withSymbolicTraits(.traitBold)?.withDesign(.rounded) {
            appearance.largeTitleTextAttributes = [
                .font: UIFont(descriptor: largeDescriptor, size: 0)
            ]
        }

        if let inlineDescriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .headline)
            .withDesign(.rounded)
        {
            appearance.titleTextAttributes = [.font: UIFont(descriptor: inlineDescriptor, size: 0)]
        }

        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }

    var body: some Scene {
        WindowGroup {
            HomeView(controller: controller).tint(.brand)
        }
    }

    init() { Self.configureNavigationBarAppearance() }
}
