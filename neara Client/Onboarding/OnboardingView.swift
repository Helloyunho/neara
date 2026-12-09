//
//  OnboardingView.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import CoreGraphics
import Foundation
import SwiftUI
import UIKit

struct OnboardingView: View {
    // MARK: - Private Properties

    private var welcomePage: some View {
        onboardingPage(
            title: "neara", subtitle: "Far away, right beside you.",
            message:
                "Turn your device into a crisp wireless display for your Mac, with touch, keyboard, and audio."
        )
    }

    private var findMacPage: some View {
        onboardingPage(
            title: "Find your Mac", subtitle: nil,
            message:
                "neara uses Local Network access to discover nearby Macs automatically. iOS will ask for permission when you continue."
        )
    }

    private var pairQRPage: some View {
        onboardingPage(
            title: "Pair with a QR code", subtitle: nil,
            message:
                "The first time you connect to a Mac, scan the QR code shown on its screen. iOS will ask for Camera permission when you scan."
        )
    }

    private var getMacAppPage: some View {
        onboardingPage(
            title: "Get neara for Mac", subtitle: nil,
            message: "Open neara on your Mac, then tap it here when it appears.")
    }

    private var primaryActionButton: some View {
        Button {
            advance()
        } label: {
            Text(currentPage == 3 ? "Done" : "Continue").font(.headline).fontDesign(.rounded).frame(
                maxWidth: 320
            ).padding(.vertical, 4)
        }.buttonStyle(.borderedProminent).controlSize(.large)
    }

    // MARK: - Private Methods

    private func onboardingPage(title: LocalizedStringKey, subtitle: LocalizedStringKey?,
        message: LocalizedStringKey
    ) -> some View {
        VStack(spacing: 20) {
            Spacer()
            VStack(spacing: 10) {
                Text(title).font(.largeTitle.weight(.bold)).fontDesign(.rounded).foregroundStyle(
                    .primary
                ).multilineTextAlignment(.center)

                if let subtitle {
                    Text(subtitle).font(.title3.weight(.medium)).fontDesign(.rounded)
                        .foregroundStyle(Color.brand).multilineTextAlignment(.center)
                }

                Text(message).font(.body).foregroundStyle(.secondary).multilineTextAlignment(
                    .center
                ).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 420).padding(.top, 4)
            }

            Spacer()
        }.padding(.horizontal, 28)
    }

    private func advance() {
        switch currentPage {
        case 0: withAnimation { currentPage = 1 }

        case 1:
            controller.setSceneActive(true)
            controller.updateHostDiscoveryState()
            withAnimation { currentPage = 2 }

        case 2: withAnimation { currentPage = 3 }

        default: onFinish()
        }
    }

    // MARK: - Properties

    @Bindable var controller: ClientController

    let onFinish: () -> Void

    @State private var currentPage = 0

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()

                Button("Skip") { onFinish() }.font(.body.weight(.medium)).foregroundStyle(
                    .secondary
                ).padding(.horizontal, 20).padding(.top, 16).accessibilityLabel("Skip welcome")
            }

            TabView(selection: $currentPage) {
                welcomePage.tag(0)

                findMacPage.tag(1)

                pairQRPage.tag(2)

                getMacAppPage.tag(3)
            }.tabViewStyle(.page(indexDisplayMode: .always)).indexViewStyle(
                .page(backgroundDisplayMode: .always))

            primaryActionButton.padding(.horizontal, 28).padding(.bottom, 32).padding(.top, 12)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(
            Color(uiColor: .systemBackground).ignoresSafeArea()
        ).tint(.brand)
    }
}
