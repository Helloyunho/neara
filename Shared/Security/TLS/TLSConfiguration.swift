//
//  TLSConfiguration.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import CryptoKit
import Foundation
import Network
import Security
import os

enum TLSConfiguration {
    // MARK: - Private Types

    private nonisolated final class PeerCertificateBox: @unchecked Sendable {
        var certificate: SecCertificate?
    }

    // MARK: - Private Methods

    private static func makeBaseTLSOptions() -> NWProtocolTLS.Options {
        let tls = NWProtocolTLS.Options()
        applyBaseSecurity(to: tls.securityProtocolOptions)
        return tls
    }

    /// TLS 1.3 only, no resumption or tickets: every connection runs a
    /// full handshake with certificate checks.
    private static func applyBaseSecurity(to options: sec_protocol_options_t) {
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
    }

    private static func installLocalIdentity(
        _ identity: SecIdentity, into options: sec_protocol_options_t
    ) throws {
        guard let localIdentity = sec_identity_create(identity) else {
            throw TLSIdentityError.identityConversionFailed
        }

        sec_protocol_options_set_local_identity(options, localIdentity)
    }

    private static func installPeerVerification(
        into options: sec_protocol_options_t, expectedFingerprint: Data, expectedRole: DeviceRole
    ) {
        installPeerVerification(
            into: options, allowedFingerprints: { [expectedFingerprint] },
            expectedRole: expectedRole)
    }

    private static func installPeerVerification(
        into options: sec_protocol_options_t,
        allowedFingerprints: @escaping @Sendable () -> Set<Data>, expectedRole: DeviceRole
    ) {
        sec_protocol_options_set_peer_authentication_required(options, true)

        let verificationQueue = DispatchQueue(label: "neara.tls.verification")

        sec_protocol_options_set_verify_block(
            options,
            { _, trust, complete in
                let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
                let allowed = allowedFingerprints()

                do {
                    _ = try TLSPeerVerifier.validate(
                        trust: secTrust, allowedFingerprints: allowed, expectedRole: expectedRole)

                    NearaLog.security.info(
                        "TLS peer verified: \(String(describing: expectedRole), privacy: .public)")

                    complete(true)
                } catch {
                    NearaLog.security.error(
                        "TLS peer verification failed: \(String(describing: error), privacy: .public)"
                    )

                    complete(false)
                }
            }, verificationQueue)
    }

    private static func installMutualAuthentication(
        into options: sec_protocol_options_t, identity: SecIdentity,
        allowedPeerFingerprints: @escaping @Sendable () -> Set<Data>, expectedPeerRole: DeviceRole
    ) throws {
        try installLocalIdentity(identity, into: options)

        installPeerVerification(
            into: options, allowedFingerprints: allowedPeerFingerprints,
            expectedRole: expectedPeerRole)
    }

    // MARK: - Types

    enum TLSIdentityError: Error { case identityConversionFailed }

    // MARK: - Properties

    static let sessionALPN = "neara/5"

    /// Seconds between QUIC keepalives. Set on the connection once it is
    /// ready, so an idle but healthy connection stays open while the
    /// 5 s idle timeout still drops a peer that has gone silent.
    static let sessionKeepaliveInterval: UInt16 = 1

    /// Initial and sliding window size for peer-initiated unidirectional
    /// streams (one per video frame).
    static let sessionInitialMaxUnidirectionalStreams = 1024

    static let pairingALPN = "neara-pair/1"

    // MARK: - Methods

    static func fingerprint(of certificate: SecCertificate) -> Data {
        let der = SecCertificateCopyData(certificate) as Data

        return Data(SHA256.hash(data: der))
    }

    /// The peer's verified fingerprint from a finished handshake, TLS
    /// or QUIC.
    static func verifiedPeerFingerprint(
        from securityMetadata: sec_protocol_metadata_t, allowedFingerprints: Set<Data>,
        expectedRole: DeviceRole
    ) -> Data? {
        let box = PeerCertificateBox()

        _ = sec_protocol_metadata_access_peer_certificate_chain(securityMetadata) { certificate in
            if box.certificate == nil {
                box.certificate = sec_certificate_copy_ref(certificate).takeRetainedValue()
            }
        }

        guard let leafCertificate = box.certificate else { return nil }

        return try? TLSPeerVerifier.validate(
            certificate: leafCertificate, allowedFingerprints: allowedFingerprints,
            expectedRole: expectedRole)
    }

    /// QUIC options for a session connection, or for a stream or the
    /// datagram flow extracted from one.
    static func sessionQUICOptions(datagram: Bool = false, unidirectional: Bool = false)
        -> NWProtocolQUIC.Options
    {
        let quic = NWProtocolQUIC.Options(alpn: [sessionALPN])
        applyBaseSecurity(to: quic.securityProtocolOptions)
        quic.idleTimeout = 5000
        quic.maxDatagramFrameSize = 1400
        quic.initialMaxData = 16 * 1024 * 1024
        quic.initialMaxStreamDataUnidirectional = 4 * 1024 * 1024
        quic.initialMaxStreamDataBidirectionalLocal = 1 * 1024 * 1024
        quic.initialMaxStreamDataBidirectionalRemote = 1 * 1024 * 1024
        quic.initialMaxStreamsBidirectional = 16
        quic.initialMaxStreamsUnidirectional = sessionInitialMaxUnidirectionalStreams
        quic.isDatagram = datagram
        quic.direction = unidirectional ? .unidirectional : .bidirectional
        return quic
    }

    static func quicClientParameters(
        identity: SecIdentity, expectedHostFingerprint: Data,
        requiredInterface: NWInterface? = nil
    ) throws -> NWParameters {
        let quic = sessionQUICOptions()

        try installMutualAuthentication(
            into: quic.securityProtocolOptions, identity: identity,
            allowedPeerFingerprints: { [expectedHostFingerprint] }, expectedPeerRole: .host)

        let parameters = NWParameters(quic: quic)
        parameters.serviceClass = .interactiveVideo
        if let requiredInterface {
            parameters.requiredInterface = requiredInterface
            parameters.prohibitedInterfaceTypes = [.wifi, .cellular]
        } else {
            parameters.includePeerToPeer = true
        }
        return parameters
    }

    static func quicServerParameters(
        identity: SecIdentity, allowedClientFingerprints: @escaping @Sendable () -> Set<Data>
    ) throws -> NWParameters {
        let quic = sessionQUICOptions()

        try installMutualAuthentication(
            into: quic.securityProtocolOptions, identity: identity,
            allowedPeerFingerprints: allowedClientFingerprints, expectedPeerRole: .client)

        let parameters = NWParameters(quic: quic)
        parameters.serviceClass = .interactiveVideo
        parameters.includePeerToPeer = true
        parameters.allowLocalEndpointReuse = true
        return parameters
    }

    static func verifyPairingALPN(_ connection: NWConnection) -> Bool {
        guard
            let metadata = connection.metadata(definition: NWProtocolTLS.definition)
                as? NWProtocolTLS.Metadata,
            let negotiated = sec_protocol_metadata_copy_negotiated_protocol(
                metadata.securityProtocolMetadata)
        else { return false }

        defer { free(UnsafeMutablePointer(mutating: negotiated)) }

        return String(cString: negotiated) == pairingALPN
    }

    static func pairingServerParameters(identity: SecIdentity) throws -> NWParameters {
        let tls = makeBaseTLSOptions()
        let options = tls.securityProtocolOptions

        try installLocalIdentity(identity, into: options)

        sec_protocol_options_set_peer_authentication_required(options, false)
        sec_protocol_options_add_tls_application_protocol(options, pairingALPN)
        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }

    static func pairingClientParameters(expectedHostFingerprint: Data) -> NWParameters {
        let tls = makeBaseTLSOptions()
        let options = tls.securityProtocolOptions

        installPeerVerification(
            into: options, expectedFingerprint: expectedHostFingerprint, expectedRole: .host)
        sec_protocol_options_add_tls_application_protocol(options, pairingALPN)
        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }
}
