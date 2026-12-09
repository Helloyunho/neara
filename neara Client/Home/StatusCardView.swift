//
//  StatusCardView.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import CoreGraphics
import Foundation
import SwiftUI
import UIKit

struct StatusCardView: View {
    let status: FriendlyStatus
    var showDetails: Bool = false
    var nearlingSize: CGFloat = 120
    var animated: Bool = true

    var body: some View {
        VStack(spacing: 8) {
            Text(status.title).font(.title3.weight(.semibold)).fontDesign(.rounded)
                .foregroundStyle(.primary).multilineTextAlignment(.center)

            Text(status.message).font(.body).foregroundStyle(.secondary).multilineTextAlignment(
                .center
            ).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 380)

            if showDetails, let rawDetail = status.rawDetail, !rawDetail.isEmpty {
                Text(rawDetail).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(
                        horizontal: false, vertical: true
                    ).padding(.horizontal, 12).padding(.vertical, 8).background(
                        Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    ).textSelection(.enabled).padding(.top, 4)
            }
        }
    }
}
