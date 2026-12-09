//
//  ApprovalWindowView.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import SwiftUI

struct ApprovalWindowView: View {
    // MARK: - Private Methods

    private func approvalCard(for approval: PendingApproval) -> some View {
        PendingSessionRequestView(
            deviceName: approval.deviceName, requestID: approval.id,
            baseCapabilities: baseCapabilities(for: approval), extraCapabilities: approval.extra,
            isPermissionChange: approval.kind == .permissionChange,
            onApprove: { capabilities in
                controller.resolveApproval(
                    id: approval.id, connectionID: approval.connectionID,
                    answer: .allow(capabilities))
            },
            onDecline: {
                controller.resolveApproval(
                    id: approval.id, connectionID: approval.connectionID, answer: .deny)
            }
        ).id(approval.id)
    }

    private func baseCapabilities(for approval: PendingApproval) -> SessionCapabilities {
        guard let peer = controller.peer(for: approval.connectionID) else {
            return [.videoStreaming]
        }

        switch approval.kind {
        case .session: return peer.pendingSessionBaseCapabilities ?? [.videoStreaming]
        case .permissionChange:
            return peer.pendingPermissionChange?.baseCapabilities ?? [.videoStreaming]
        }
    }

    // MARK: - Properties

    @Bindable var controller: HostController

    @Environment(\.dismissWindow) private var dismissWindow

    // MARK: - Body

    var body: some View {
        Group {
            let pending = controller.approvalLedger.pending
            if !pending.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
//                    HStack {
//                        Spacer()
//                        NearlingView(mood: .waiting, size: 72)
//                        Spacer()
//                    }

                    if pending.count > 1 {
                        Text("\(pending.count) pending requests").font(.caption.weight(.medium))
                            .foregroundStyle(.secondary).frame(
                                maxWidth: .infinity, alignment: .center)
                    }

                    if pending.count == 1, let approval = pending.first {
                        approvalCard(for: approval)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(pending) { approval in approvalCard(for: approval) }
                            }
                        }.frame(maxHeight: 520)
                    }
                }.padding(12).frame(width: 360)
            } else {
                Color.clear.frame(width: 1, height: 1).task { dismissWindow(id: "approval") }
            }
        }.onAppear {
            if controller.approvalLedger.pending.isEmpty { dismissWindow(id: "approval") }
        }.onChange(of: controller.approvalLedger.pending.isEmpty) { _, isEmpty in
            if isEmpty { dismissWindow(id: "approval") }
        }
    }
}
