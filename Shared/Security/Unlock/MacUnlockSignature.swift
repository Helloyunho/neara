//
//  MacUnlockSignature.swift
//  neara
//
//  Created by Helloyunho on 12/8/26.
//

import CryptoKit
import Foundation

/// The bytes the iPad's Secure Enclave key signs to authorize one unlock,
/// and the Mac-side check of that signature.
nonisolated enum MacUnlockSignature {
    private static let label = Data("neara.mac-unlock.v1".utf8)

    /// Binds the nonce to the session and to both devices, so a proof
    /// made for one session, iPad or Mac is worthless anywhere else.
    static func signedPayload(
        sessionID: UUID, clientFingerprint: Data, hostFingerprint: Data, nonce: Data
    ) -> Data {
        var uuid = sessionID.uuid
        var payload = label
        payload.append(Swift.withUnsafeBytes(of: &uuid) { Data($0) })
        payload.append(clientFingerprint)
        payload.append(hostFingerprint)
        payload.append(nonce)

        return payload
    }

    static func isValidPublicKey(_ x963Representation: Data) -> Bool {
        (try? P256.Signing.PublicKey(x963Representation: x963Representation)) != nil
    }

    static func verify(signature: Data, payload: Data, publicKey: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
            let signature = try? P256.Signing.ECDSASignature(derRepresentation: signature)
        else { return false }

        return key.isValidSignature(signature, for: payload)
    }
}
