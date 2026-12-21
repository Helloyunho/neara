//
//  FileTransferOverlay.swift
//  neara Client
//
//  Created by Helloyunho on 12/20/26.
//

import SwiftUI

/// Shows files going to or arriving from the Mac, with progress and save/cancel controls.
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

    /// Takes touches in a full-size area without making the row any taller.
    private func closeButton(_ label: LocalizedStringKey, action: @escaping () -> Void) -> some View
    {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.7))
                .frame(width: 44, height: 44).contentShape(.rect)
        }.buttonStyle(.plain).padding(-12).accessibilityLabel(label)
    }

    private func outgoingRow(_ item: ClientFileSender.Item, sender: ClientFileSender) -> some View {
        HStack(spacing: 10) {
            icon(for: item.phase)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.callout.weight(.medium)).lineLimit(1)

                detail(for: item).font(.caption)
            }.foregroundStyle(.white)

            Spacer(minLength: 8)

            if !item.isFinished {
                closeButton("Cancel sending") { sender.cancel(item.id) }
            }
        }
    }

    @ViewBuilder private func incomingRow(
        _ item: ClientFileReceiver.Item, receiver: ClientFileReceiver
    ) -> some View {
        HStack(spacing: 10) {
            switch item.phase {
            case .receiving: Image(systemName: "arrow.down.circle").foregroundStyle(.white)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.callout.weight(.medium)).lineLimit(1)

                switch item.phase {
                case .receiving:
                    Text(Int64(item.received), format: .byteCount(style: .file)).font(.caption)
                case .done: Text("Saved to neara in the Files app").font(.caption)
                case .failed: Text("Couldn't receive").font(.caption)
                }
            }.foregroundStyle(.white)

            Spacer(minLength: 8)

            if case .done(let url) = item.phase {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up").font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                }.buttonStyle(.plain).accessibilityLabel("Share \(item.name)")
            }

            closeButton(item.phase == .receiving ? "Cancel receiving" : "Dismiss") {
                receiver.dismiss(item.id)
            }
        }
    }

    // MARK: - Properties

    let sender: ClientFileSender?
    let receiver: ClientFileReceiver?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let receiver {
                ForEach(receiver.items.suffix(3)) { item in
                    incomingRow(item, receiver: receiver)
                }
            }

            if let sender {
                ForEach(sender.items.suffix(3)) { item in
                    outgoingRow(item, sender: sender)
                }
            }
        }
        .padding(14).frame(maxWidth: 360)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
        .task(id: sender?.items.allSatisfy(\.isFinished) ?? true) {
            guard let sender, sender.hasFinishedItems, sender.items.allSatisfy(\.isFinished) else {
                return
            }

            try? await Task.sleep(for: .seconds(4))

            if !Task.isCancelled { sender.dismissFinished() }
        }
    }
}
