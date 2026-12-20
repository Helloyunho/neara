//
//  FileTransferOverlay.swift
//  neara Client
//
//  Created by Helloyunho on 12/20/26.
//

import SwiftUI

/// Shows files going to the Mac, with progress and a way to stop one.
struct FileTransferOverlay: View {
    // MARK: - Private Methods

    private func message(for failure: ClientFileSender.Failure) -> LocalizedStringKey {
        switch failure {
        case .unreadable: return "Can't read this file"
        case .tooLarge: return "Too big for your Mac"
        case .busy: return "Your Mac is receiving another file"
        case .failed: return "Couldn't send"
        }
    }

    @ViewBuilder private func icon(for phase: ClientFileSender.Phase) -> some View {
        switch phase {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .waiting, .sending: Image(systemName: "arrow.up.circle").foregroundStyle(.white)
        }
    }

    @ViewBuilder private func detail(for item: ClientFileSender.Item) -> some View {
        switch item.phase {
        case .done: Text("Saved to Downloads on your Mac")
        case .failed(let failure): Text(message(for: failure))
        case .waiting: Text("Waiting")
        case .sending: Text(Int64(item.acknowledged), format: .byteCount(style: .file))
        }
    }

    private func row(_ item: ClientFileSender.Item) -> some View {
        HStack(spacing: 10) {
            icon(for: item.phase)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.callout.weight(.medium)).lineLimit(1)

                detail(for: item).font(.caption)
            }.foregroundStyle(.white)

            Spacer(minLength: 8)

            if !item.isFinished {
                Button {
                    sender.cancel(item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.7))
                }.buttonStyle(.plain).accessibilityLabel("Cancel sending")
            }
        }
    }

    // MARK: - Properties

    let sender: ClientFileSender

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(sender.items.suffix(3)) { item in row(item) }
        }
        .padding(14).frame(maxWidth: 360)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
        .task(id: sender.items.allSatisfy(\.isFinished)) {
            guard sender.hasFinishedItems, sender.items.allSatisfy(\.isFinished) else { return }

            try? await Task.sleep(for: .seconds(4))

            if !Task.isCancelled { sender.dismissFinished() }
        }
    }
}
