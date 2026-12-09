//
//  HostPeerRoutingTest.swift
//  neara Server
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct HostPeerRoutingTest {
    enum TestError: Error {
        case failed(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        func check(
            _ condition: Bool,
            _ description: String
        ) throws {
            guard condition else {
                throw TestError.failed(description)
            }

            print("[HostPeerRouting] PASS:", description)
        }

        let fpA = Data(repeating: 0xAA, count: 32)
        let fpB = Data(repeating: 0xBB, count: 32)
        let connA1 = UUID()
        let connA2 = UUID()
        let connB = UUID()
        let unknownConn = UUID()

        // MARK: - messageForAIsRoutedToA

        var router = HostPeerRouter()
        let replacedA = router.add(connectionID: connA1, fingerprint: fpA)
        let replacedB = router.add(connectionID: connB, fingerprint: fpB)

        try check(
            replacedA == nil && replacedB == nil && router.count == 2,
            "adding two distinct peers replaces nothing"
        )

        var deliveredToA: [String] = []
        var deliveredToB: [String] = []

        func route(_ payload: String, connectionID: UUID) -> Bool {
            guard let fp = router.fingerprint(for: connectionID) else {
                return false
            }

            if fp == fpA && router.connectionID(for: fpA) == connectionID {
                deliveredToA.append(payload)
                return true
            }

            if fp == fpB && router.connectionID(for: fpB) == connectionID {
                deliveredToB.append(payload)
                return true
            }

            return false
        }

        let routedA = route("touch-A", connectionID: connA1)
        try check(
            routedA && deliveredToA == ["touch-A"] && deliveredToB.isEmpty,
            "messageForAIsRoutedToA"
        )

        // MARK: - unknownConnectionIsDropped

        let routedUnknown = route("touch-unknown", connectionID: unknownConn)
        try check(
            !routedUnknown && !router.contains(connectionID: unknownConn)
                && router.fingerprint(for: unknownConn) == nil && deliveredToA == ["touch-A"]
                && deliveredToB.isEmpty,
            "unknownConnectionIsDropped"
        )

        // MARK: - reconnectSameFingerprintReplacesOnlyThatPeer

        let replacedOnReconnect = router.add(
            connectionID: connA2,
            fingerprint: fpA
        )
        try check(
            replacedOnReconnect == connA1 && !router.contains(connectionID: connA1)
                && router.connectionID(for: fpA) == connA2
                && router.connectionID(for: fpB) == connB
                && router.count == 2,
            "reconnectSameFingerprintReplacesOnlyThatPeer"
        )

        try check(
            !route("stale-A1", connectionID: connA1) && route("fresh-A2", connectionID: connA2)
                && route("still-B", connectionID: connB)
                && deliveredToA == ["touch-A", "fresh-A2"]
                && deliveredToB == ["still-B"],
            "stale replaced connection is dropped while new A2 and B route cleanly"
        )

        // Removing the already-replaced connA1 must not disturb connA2.
        let removedStale = router.remove(connectionID: connA1)
        try check(
            removedStale == nil && router.connectionID(for: fpA) == connA2
                && router.connectionID(for: fpB) == connB,
            "removing already-replaced connection does not affect replacement"
        )

        // MARK: - endingAKeepsB

        router.remove(connectionID: connA2)
        try check(
            !router.contains(connectionID: connA2) && router.connectionID(for: fpA) == nil
                && router.contains(connectionID: connB)
                && router.connectionID(for: fpB) == connB
                && router.count == 1,
            "endingAKeepsB"
        )

        try check(
            !route("after-end-A", connectionID: connA2)
                && route("after-end-B", connectionID: connB)
                && deliveredToB == ["still-B", "after-end-B"],
            "after ending A, messages for A are dropped and B keeps receiving"
        )

        print("[HostPeerRouting] ALL CHECKS PASSED")
    }
}
