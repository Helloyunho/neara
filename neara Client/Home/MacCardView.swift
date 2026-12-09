//
//  MacCardView.swift
//  neara Client
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SwiftUI
import UIKit

struct MacCardView: View {
    // MARK: - Private Properties

    private var isPaired: Bool {
        if case .paired = entry.kind { return true }
        return false
    }

    private var subtitleText: String {
        switch entry.kind {
        case .paired:
            if entry.isNearby { return String(localized: "Nearby") }
            return entry.addressText
                ?? String(
                    localized: "Saved",
                    comment: "Subtitle for a paired Mac reached through a saved address.")

        case .nearbyUnpaired, .manualUnpaired: return String(localized: "Not paired - tap to pair")
        }
    }

    private var secondaryAddressText: String? {
        switch entry.kind {
        case .paired: return entry.isNearby ? entry.addressText : nil

        case .manualUnpaired: return entry.addressText

        case .nearbyUnpaired: return nil
        }
    }

    private var accessibilityDescription: String {
        var parts = [entry.name]

        switch entry.kind {
        case .paired:
            parts.append(
                String(
                    localized: "paired", comment: "Accessibility description part for a Mac card."))
            if entry.isNearby {
                parts.append(
                    String(
                        localized: "nearby",
                        comment: "Accessibility description part for a Mac card."))
            } else if let address = entry.addressText {
                parts.append(address)
            } else {
                parts.append(
                    String(
                        localized: "saved",
                        comment: "Accessibility description part for a Mac card."))
            }

        case .nearbyUnpaired:
            parts.append(
                String(
                    localized: "not paired",
                    comment: "Accessibility description part for a Mac card."))
            parts.append(
                String(
                    localized: "nearby", comment: "Accessibility description part for a Mac card."))

        case .manualUnpaired:
            parts.append(
                String(
                    localized: "not paired",
                    comment: "Accessibility description part for a Mac card."))
            if let address = entry.addressText { parts.append(address) }
        }

        return parts.joined(separator: ", ")
    }

    private var accessibilityHintText: String {
        isPaired
            ? String(localized: "Double-tap to connect") : String(localized: "Double-tap to pair")
    }

    @ViewBuilder private var contextMenuContent: some View {
        switch entry.kind {
        case .paired(let fingerprint):
            Button {
                onEditAddress?(fingerprint)
            } label: {
                Label("Edit address...", systemImage: "network")
            }

            Button(role: .destructive) {
                onForget?(fingerprint)
            } label: {
                Label("Forget this Mac", systemImage: "trash")
            }

        case .manualUnpaired(let id):
            Button(role: .destructive) {
                onRemoveManual?(id)
            } label: {
                Label("Remove", systemImage: "trash")
            }

        case .nearbyUnpaired: EmptyView()
        }
    }

    // MARK: - Properties

    let entry: HomeMacEntry
    let onTap: () -> Void

    var onEditAddress: ((Data) -> Void)? = nil
    var onForget: ((Data) -> Void)? = nil
    var onRemoveManual: ((UUID) -> Void)? = nil

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(
                            isPaired
                                ? Color.brand.opacity(0.16) : Color.secondary.opacity(0.14)
                        ).frame(width: 48, height: 48)

                        Image(systemName: "desktopcomputer").font(
                            .system(size: 22, weight: .medium)
                        ).foregroundStyle(isPaired ? Color.brand : Color.secondary)
                    }.accessibilityHidden(true)

                    Spacer()

                    if entry.isNearby {
                        HStack(spacing: 5) {
                            Circle().fill(Color.green).frame(width: 8, height: 8)
                                .accessibilityHidden(true)

                            Text("Nearby").font(.caption2.weight(.medium)).foregroundStyle(
                                .secondary)
                        }.padding(.horizontal, 8).padding(.vertical, 4).background(
                            Color(uiColor: .tertiarySystemFill), in: Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name).font(.headline).fontDesign(.rounded).foregroundStyle(.primary)
                        .lineLimit(2).multilineTextAlignment(.leading)

                    Text(subtitleText).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)

                    if let secondaryAddressText {
                        Text(secondaryAddressText).font(.caption.monospaced()).foregroundStyle(
                            .tertiary
                        ).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(18).frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                ).overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
                        Color.primary.opacity(0.08), lineWidth: 1))
        }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityLabel(
            accessibilityDescription
        ).accessibilityHint(accessibilityHintText).contextMenu { contextMenuContent }
    }
}
