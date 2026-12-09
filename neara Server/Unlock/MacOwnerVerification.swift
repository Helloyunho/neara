//
//  MacOwnerVerification.swift
//  neara Server
//
//  Created by Helloyunho on 12/8/26.
//

import Foundation
import LocalAuthentication
import OpenDirectory

/// Checks that the person at the Mac is its owner, and that a typed
/// password really is that account's login password.
enum MacOwnerVerification {
    /// Touch ID, Apple Watch or the login password, via the system sheet.
    static func authenticateOwner(reason: String) async -> Bool {
        let context = LAContext()

        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) {
                success, _ in continuation.resume(returning: success)
            }
        }
    }

    /// Verifying here keeps a mistyped password out of the Keychain,
    /// where it would later burn attempts on the real lock screen.
    static func isLoginPassword(_ password: String) async -> Bool {
        let userName = NSUserName()

        return await Task.detached(priority: .userInitiated) {
            do {
                let node = try ODNode(
                    session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
                let record = try node.record(
                    withRecordType: kODRecordTypeUsers, name: userName, attributes: nil)

                try record.verifyPassword(password)

                return true
            } catch { return false }
        }.value
    }
}
