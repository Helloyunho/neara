//
//  HomeStatusBanners.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import SwiftUI
import UIKit

struct HomeStatusBanners: View {
    let controller: ClientController
    let showDiagnostics: Bool
    let showPairingBanner: Bool

    var body: some View {
        if case .failed(let rawMessage) = controller.identityState {
            VStack(spacing: 12) {
                StatusCardView(
                    status: FriendlyStatus.make(.identityFailed, raw: rawMessage),
                    showDetails: showDiagnostics, nearlingSize: 80)

                Button("Try again") { controller.retryIdentity() }.buttonStyle(.borderedProminent)
            }.frame(maxWidth: .infinity).padding(16).background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }

        if let trustRemovalError = controller.trustRemovalError {
            VStack(alignment: .leading, spacing: 8) {
                Label("Unable to remove trusted Mac", systemImage: "exclamationmark.shield").font(
                    .headline
                ).fontDesign(.rounded).foregroundStyle(Color.red)

                if showDiagnostics {
                    Text(trustRemovalError).font(.caption.monospaced()).foregroundStyle(.secondary)
                }

                Text("Connections are disabled until removal succeeds.").font(.caption)
                    .foregroundStyle(.secondary)

                Button("Retry removal") { controller.retryPendingTrustRemoval() }.buttonStyle(
                    .bordered
                ).disabled(controller.isRemovingTrust)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }

        if showPairingBanner {
            HStack(spacing: 12) {
                if controller.isRingingDoorbell {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "info.circle.fill").foregroundStyle(Color.brand)
                        .accessibilityHidden(true)
                }

                if let friendly = controller.pairingFriendlyStatus, !controller.isRingingDoorbell {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(friendly.title).font(.subheadline.weight(.semibold)).fontDesign(
                            .rounded
                        ).foregroundStyle(.primary)

                        Text(friendly.message).font(.callout).foregroundStyle(.secondary).fixedSize(
                            horizontal: false, vertical: true)

                        if showDiagnostics, let raw = friendly.rawDetail, !raw.isEmpty {
                            Text(raw).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    Text(controller.pairingStatus).font(.callout).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if controller.isRingingDoorbell {
                    Button("Cancel") { controller.cancelPairing() }.buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button {
                        controller.pairingStatus = ""
                        controller.pairingFriendlyStatus = nil
                    } label: {
                        Image(systemName: "xmark").font(.caption.weight(.semibold))
                    }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(
                        "Dismiss status message")
                }
            }.padding(.horizontal, 16).padding(.vertical, 12).background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}
