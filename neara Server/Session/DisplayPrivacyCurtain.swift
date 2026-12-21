//
//  DisplayPrivacyCurtain.swift
//  neara Server
//
//  Created by Helloyunho on 12/20/26.
//

import CoreGraphics
import Foundation
import Observation

/// One session's hold on a dimmed Mac display, let go when the session ends.
@MainActor @Observable final class DisplayPrivacyCurtain {
    // MARK: - Private Properties

    private let id = UUID()
    private let dimmer: DisplayDimmer
    private var displayID: CGDirectDisplayID?

    // MARK: - Properties

    var isActive: Bool { displayID.map(dimmer.isDimmed) ?? false }

    // MARK: - Initialization

    init(dimmer: DisplayDimmer? = nil) { self.dimmer = dimmer ?? .shared }

    isolated deinit { restore() }

    // MARK: - Methods

    func apply(displayID: CGDirectDisplayID) {
        if self.displayID != displayID { restore() }

        self.displayID = dimmer.dim(displayID, for: id) ? displayID : nil
    }

    func restore() {
        guard let displayID else { return }

        self.displayID = nil
        dimmer.release(displayID, for: id)
    }
}
