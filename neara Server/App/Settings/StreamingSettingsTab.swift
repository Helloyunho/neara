//
//  StreamingSettingsTab.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation
import SwiftUI

struct StreamingSettingsTab: View {
    // MARK: - Private Properties

    private static let maximumBitRateChoicesMbps = [10, 20, 35, 50, 80]

    private var maximumBitRateChoicesBps: [Int] {
        var choices = Self.maximumBitRateChoicesMbps.map { $0 * 1_000_000 }

        if !choices.contains(settings.maximumBitRate) {
            choices.append(settings.maximumBitRate)
            choices.sort()
        }

        return choices
    }

    // MARK: - Private Methods

    private func formatBitRate(_ bitsPerSecond: Int) -> String {
        if bitsPerSecond % 1_000_000 == 0 {
            return String(
                localized: "\(bitsPerSecond / 1_000_000) Mbps",
                comment: "Bitrate in megabits per second.")
        }

        let mbps = (Double(bitsPerSecond) / 1_000_000.0).formatted(
            .number.precision(.fractionLength(1)))
        return String(localized: "\(mbps) Mbps", comment: "Bitrate in megabits per second.")
    }

    // MARK: - Properties

    @Bindable var controller: HostController
    @Bindable var settings: HostSettings

    var body: some View {
        Form {
            Section {
                Picker("Maximum bitrate", selection: $settings.maximumBitRate) {
                    ForEach(maximumBitRateChoicesBps, id: \.self) { bps in
                        Text(formatBitRate(bps)).tag(bps)
                    }
                }.onChange(of: settings.maximumBitRate) { _, newValue in
                    controller.applyHostMaximumBitRate(newValue)
                }
            } footer: {
                Text("Caps the video bitrate that neara will send to any device.").font(.caption)
                    .foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
}
