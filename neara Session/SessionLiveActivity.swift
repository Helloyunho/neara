//
//  SessionLiveActivity.swift
//  neara Session
//
//  Created by Helloyunho on 12/20/26.
//

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct SessionLiveActivity: Widget {
    // MARK: - Private Methods

    private func status(_ state: SessionActivityAttributes.ContentState) -> LocalizedStringKey {
        state.isVideoPaused ? "Audio only while neara is in the background" : "Streaming"
    }

    private func disconnectButton(compact: Bool) -> some View {
        Button(intent: EndSessionIntent()) {
            if compact {
                Image(systemName: "xmark")
            } else {
                Label("Disconnect", systemImage: "xmark")
            }
        }.tint(.red)
    }

    // MARK: - Body

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivityAttributes.self) { context in
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(context.attributes.macName, systemImage: "display").font(.headline)

                    Text(status(context.state)).font(.caption).foregroundStyle(.secondary)

                    Text(context.attributes.startedAt, style: .timer).font(
                        .caption.monospacedDigit()
                    )
                    .foregroundStyle(.secondary)
                }

                Spacer()

                disconnectButton(compact: false).buttonStyle(.bordered)
            }.padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.macName, systemImage: "display").font(.headline)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    disconnectButton(compact: true).buttonStyle(.bordered)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(status(context.state)).font(.caption).foregroundStyle(.secondary)

                        Spacer()

                        Text(context.attributes.startedAt, style: .timer).font(
                            .caption.monospacedDigit())
                    }
                }
            } compactLeading: {
                Image(systemName: "display")
            } compactTrailing: {
                Text(context.attributes.startedAt, style: .timer).font(.caption.monospacedDigit())
                    .frame(maxWidth: 48)
            } minimal: {
                Image(systemName: "display")
            }
        }
    }
}
