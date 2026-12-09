//
//  PairingSecret.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import CryptoKit
import Foundation
import Security

enum PairingSecretError: Error { case generationFailed(OSStatus) }

enum PairingSecret {
    static func generate() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)

        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }

        guard status == errSecSuccess else { throw PairingSecretError.generationFailed(status) }

        return Data(bytes)
    }

    static func matches(expected: Data, received: Data) -> Bool {
        guard expected.count == 32, received.count == 32 else { return false }

        let context = Data("neara-pairing-secret-v1".utf8)

        let expectedCode = Data(
            HMAC<SHA256>.authenticationCode(for: context, using: SymmetricKey(data: expected)))

        return HMAC<SHA256>.isValidAuthenticationCode(
            expectedCode, authenticating: context, using: SymmetricKey(data: received))
    }
}
