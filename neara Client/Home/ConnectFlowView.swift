//
//  ConnectFlowView.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SwiftUI
import UIKit

struct ConnectFlowView: View {
    // MARK: - Properties

    let flow: ConnectFlow

    let routeDescription: String?
    let onCancel: () -> Void

    @AppStorage("neara.showDiagnostics") private var showDiagnostics = false

    // MARK: - Body

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()

                switch flow {
                case .connecting(let name):
                    StatusCardView(
                        status: FriendlyStatus(
                            title: String(
                                localized: "Connecting to \(name)...",
                                comment: "The argument is the Mac's name."),
                            message: routeDescription
                                ?? String(localized: "Finding your Mac on the network..."),
                            rawDetail: nil), showDetails: false)

                    ProgressView().controlSize(.regular)

                case .waitingForApproval(let name):
                    StatusCardView(
                        status: FriendlyStatus(
                            title: String(
                                localized: "Waiting for \(name) to allow...",
                                comment:
                                    "Waiting for the Mac to approve the session. The argument is the Mac's name."
                            ),
                            message: String(localized: "Approve the request on your Mac to begin."),
                            rawDetail: nil), showDetails: false)

                    ProgressView().controlSize(.regular)

                case .failed(_, let status):
                    StatusCardView(status: status, showDetails: showDiagnostics)
                }

                Spacer()

                switch flow {
                case .connecting, .waitingForApproval:
                    Button("Cancel", role: .cancel) { onCancel() }.buttonStyle(.bordered)
                        .controlSize(.large)

                case .failed:
                    Button {
                        onCancel()
                    } label: {
                        Text("Back").frame(minWidth: 140)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(
                Color(uiColor: .systemBackground).ignoresSafeArea()
            ).navigationBarTitleDisplayMode(.inline)
        }.tint(.brand)
    }
}
