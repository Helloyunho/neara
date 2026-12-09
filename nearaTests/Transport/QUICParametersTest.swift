//
//  QUICParametersTest.swift
//  neara Server
//
import Foundation
import Network
import Testing

@testable import neara_Server

@Suite struct QUICParametersTest {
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

            print("[QUICParameters] PASS:", description)
        }

        let base = TLSConfiguration.sessionQUICOptions()
        try check(base.idleTimeout == 5000, "idle timeout is 5 s")
        try check(
            base.maxDatagramFrameSize == 1400,
            "datagram frames up to 1400 bytes"
        )
        try check(
            base.initialMaxStreamsUnidirectional == 1024,
            "unidirectional stream limit is 1024"
        )
        try check(
            base.initialMaxStreamsBidirectional == 16,
            "bidirectional stream limit is 16"
        )
        try check(
            base.initialMaxData == 16 * 1024 * 1024,
            "connection flow window is 16 MiB"
        )
        try check(
            base.initialMaxStreamDataUnidirectional == 4 * 1024 * 1024,
            "unidirectional stream flow window is 4 MiB"
        )
        try check(!base.isDatagram, "base options are not a datagram flow")
        try check(
            base.direction == .bidirectional,
            "base options open bidirectional streams"
        )

        try check(
            TLSConfiguration.sessionQUICOptions(datagram: true).isDatagram,
            "datagram options open the datagram flow"
        )
        try check(
            TLSConfiguration.sessionQUICOptions(unidirectional: true)
                .direction == .unidirectional,
            "unidirectional options open one-way streams"
        )

        try check(TLSConfiguration.sessionALPN == "neara/5", "ALPN is neara/5")
        try check(
            TLSConfiguration.sessionKeepaliveInterval == 1,
            "keepalive every second"
        )
    }
}
