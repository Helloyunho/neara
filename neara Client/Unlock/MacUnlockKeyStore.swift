//
//  MacUnlockKeyStore.swift
//  neara Client
//
//  Created by Helloyunho on 12/8/26.
//

import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The iPad's per-Mac unlock keys: Secure Enclave P-256 keys whose every
/// signature needs Face ID or Touch ID, and which stop working if the
/// enrolled biometrics change.
nonisolated enum MacUnlockKeyStore {
    // MARK: - Types

    enum KeyError: Error, Equatable {
        case secureEnclaveUnavailable
        case biometryUnavailable
        /// The Mac already trusts a key this iPad no longer has.
        case keyMissing
        case keyInvalidated
        case cancelled
        case failed
    }

    struct Proof: Equatable {
        let signature: Data
        /// Present only when this proof enrolled a new key with the Mac.
        let enrollmentPublicKey: Data?
    }

    // MARK: - Private Properties

    private static let service = "neara.mac-unlock.key"

    // MARK: - Private Methods

    private static func query(for macFingerprint: Data) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: macFingerprint.map { String(format: "%02x", $0) }.joined(),
            kSecAttrSynchronizable as String: false,
        ]
    }

    private static func storedKeyData(for macFingerprint: Data) -> Data? {
        var query = query(for: macFingerprint)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?

        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
            return nil
        }

        return result as? Data
    }

    private static func createKey(for macFingerprint: Data) throws
        -> SecureEnclave.P256.Signing.PrivateKey
    {
        guard SecureEnclave.isAvailable else { throw KeyError.secureEnclaveUnavailable }

        var error: Unmanaged<CFError>?

        guard
            let accessControl = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                [.privateKeyUsage, .biometryCurrentSet], &error)
        else { throw KeyError.biometryUnavailable }

        let key: SecureEnclave.P256.Signing.PrivateKey
        do { key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: accessControl) } catch {
            throw KeyError.biometryUnavailable
        }

        var attributes = query(for: macFingerprint)
        attributes[kSecValueData as String] = key.dataRepresentation
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else {
            throw KeyError.failed
        }

        return key
    }

    private static func mapSigningError(_ error: Error) -> KeyError {
        let nsError = error as NSError

        if nsError.domain == LAError.errorDomain {
            switch LAError.Code(rawValue: nsError.code) {
            case .userCancel, .appCancel, .systemCancel: return .cancelled
            case .biometryNotAvailable, .biometryNotEnrolled, .biometryLockout:
                return .biometryUnavailable
            default: return .keyInvalidated
            }
        }

        return .keyInvalidated
    }

    // MARK: - Methods

    static func hasKey(for macFingerprint: Data) -> Bool {
        storedKeyData(for: macFingerprint) != nil
    }

    static func deleteKey(for macFingerprint: Data) {
        SecItemDelete(query(for: macFingerprint) as CFDictionary)
    }

    /// Signs `payload`, which shows the Face ID / Touch ID prompt, and
    /// blocks until the person answers: call it off the main thread.
    ///
    /// When the Mac has no key for this iPad yet, a fresh one is created
    /// and its public key travels with the proof. When the Mac already
    /// has one, the stored key must exist and be unchanged.
    static func prove(
        payload: Data, macFingerprint: Data, isEnrolledOnMac: Bool, reason: String
    ) throws -> Proof {
        let context = LAContext()
        context.localizedReason = reason

        let stored = storedKeyData(for: macFingerprint)
        let key: SecureEnclave.P256.Signing.PrivateKey
        var enrollmentPublicKey: Data?

        if isEnrolledOnMac {
            guard let stored else { throw KeyError.keyMissing }

            do {
                key = try SecureEnclave.P256.Signing.PrivateKey(
                    dataRepresentation: stored, authenticationContext: context)
            } catch { throw KeyError.keyInvalidated }
        } else {
            // The Mac has no key, so any key kept here is stale.
            if stored != nil { deleteKey(for: macFingerprint) }

            key = try createKey(for: macFingerprint)
            enrollmentPublicKey = key.publicKey.x963Representation
        }

        do {
            let signature = try key.signature(for: payload).derRepresentation

            return Proof(signature: signature, enrollmentPublicKey: enrollmentPublicKey)
        } catch {
            // A key whose signing failed before the Mac ever saw it is useless.
            if enrollmentPublicKey != nil { deleteKey(for: macFingerprint) }

            throw mapSigningError(error)
        }
    }
}
