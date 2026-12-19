//
//  ClipboardTest.swift
//  neara
//
//  Created by Helloyunho on 12/20/26.
//

import Foundation
import Testing

@testable import neara_Server

@Suite struct ClipboardTextTest {
    @Test func textRoundTrips() throws {
        let payload = try #require(ClipboardText.payload(for: "héllo 안녕 🎉"))

        #expect(ClipboardText.text(from: payload) == "héllo 안녕 🎉")
    }

    @Test func emptyAndOversizedTextIsNotSynced() {
        #expect(ClipboardText.payload(for: "") == nil)
        #expect(
            ClipboardText.payload(for: String(repeating: "a", count: ClipboardText.maximumByteCount))
                != nil)
        #expect(
            ClipboardText.payload(
                for: String(repeating: "a", count: ClipboardText.maximumByteCount + 1)) == nil)
        #expect(ClipboardText.text(from: Data()) == nil)
        #expect(ClipboardText.text(from: Data([0xFF, 0xFE])) == nil)
    }
}

@Suite struct ClipboardCapabilityTest {
    @Test func clipboardIsKnownButNeverRequestedByDefault() throws {
        #expect(SessionCapabilities.known.contains(.clipboard))
        #expect(!SessionCapabilities.all.contains(.clipboard))
        try SessionCapabilities([.videoStreaming, .clipboard]).validate()
    }

    @Test func clipboardNeedsApprovalBeyondTheSavedGrant() throws {
        let decision = try PermissionCeiling.decide(
            requested: [.videoStreaming, .clipboard], savedGrant: [.videoStreaming])

        #expect(
            decision == .needsApproval(requested: [.videoStreaming, .clipboard], extra: [.clipboard]))
    }

    @Test func eachDirectionHasItsOwnSender() throws {
        let toHost = try #require(SessionMessagePolicy.policy(for: .clientClipboard))
        let toClient = try #require(SessionMessagePolicy.policy(for: .hostClipboard))

        #expect(toHost.senderRole == .client)
        #expect(toClient.senderRole == .host)
        #expect(toHost.requiredCapability == .clipboard)
        #expect(toClient.requiredCapability == .clipboard)
        #expect(toHost.maximumPayloadSize == ClipboardText.maximumByteCount)
    }

    @Test func clipboardTravelsOnTheControlLane() {
        #expect(MessageLane(.clientClipboard) == .control)
        #expect(MessageLane(.hostClipboard) == .control)
    }
}
