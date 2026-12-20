//
//  StatsOverlayView.swift
//  neara Client
//
//  Created by Helloyunho on 12/3/26.
//

import SwiftUI

struct StatsOverlayView: View {
    @ObservedObject var stats: SessionStatsCollector

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let mode = stats.appliedDisplayMode {
                let hiDPI = mode.hiDPI ? " HiDPI" : ""
                if let targetFps = stats.appliedFrameRate {
                    Text(
                        verbatim:
                            "\(mode.pixelWidth)x\(mode.pixelHeight)\(hiDPI) @\(targetFps.rawValue)")
                } else {
                    Text(verbatim: "\(mode.pixelWidth)x\(mode.pixelHeight)\(hiDPI)")
                }
            }

            if !stats.hasClockSync {
                Text("syncing clock...")
            } else if let p50 = stats.latencyP50Ms, let p95 = stats.latencyP95Ms {
                Text("latency \(Int(p50.rounded())) ms (p95 \(Int(p95.rounded())))")
            }

            if let rttMs = stats.rttMs {
                if let transport = stats.transportLabel {
                    Text("\(transport) | rtt \(Int(rttMs.rounded())) ms")
                } else {
                    Text("rtt \(Int(rttMs.rounded())) ms")
                }
            }

            if let fps = stats.presentedFps { Text("fps \(fps)") }

            if let kbps = stats.receivedKbps {
                if let codec = stats.appliedCodec {
                    let hdr = stats.appliedIsHDR ? " HDR" : ""
                    Text("\(codec.displayName)\(hdr) | \(Int(kbps.rounded())) kbps")
                } else {
                    Text("video \(Int(kbps.rounded())) kbps")
                }
            }

            if stats.presentedFps != nil || stats.skippedFrames > 0 {
                Text("skipped \(stats.skippedFrames)")
            }

            if let audioMs = stats.audioBufferedMs {
                Text("audio buf \(Int(audioMs.rounded())) ms")
            }
        }.font(.caption.monospaced()).foregroundStyle(.white).padding(.horizontal, 10).padding(
            .vertical, 8
        ).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8)).allowsHitTesting(
            false)
    }
}
