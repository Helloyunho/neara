//
//  PendingApproval.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import Foundation

struct PendingApproval: Identifiable, Equatable {
    enum Kind: Equatable {
        case session
        case permissionChange
    }

    let id: UUID
    let connectionID: UUID
    let deviceName: String
    let kind: Kind
    let extra: SessionCapabilities
    let deadline: ContinuousClock.Instant
}

enum ApprovalAnswer: Equatable {
    case allow(SessionCapabilities)
    case deny
    case timedOut
}

struct ApprovalLedger: Equatable {
    private(set) var pending: [PendingApproval] = []

    mutating func add(_ approval: PendingApproval) {
        pending.removeAll { $0.id == approval.id }
        pending.append(approval)
    }

    mutating func resolve(id: UUID, _ answer: ApprovalAnswer) -> PendingApproval? {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return nil }

        return pending.remove(at: index)
    }

    mutating func resolve(id: UUID, connectionID: UUID, _ answer: ApprovalAnswer)
        -> PendingApproval?
    {
        guard
            let index = pending.firstIndex(where: { $0.id == id && $0.connectionID == connectionID }
            )
        else { return nil }

        return pending.remove(at: index)
    }

    mutating func removeAll(for connectionID: UUID) -> [PendingApproval] {
        let removed = pending.filter { $0.connectionID == connectionID }
        pending.removeAll { $0.connectionID == connectionID }
        return removed
    }

    mutating func removeAll() -> [PendingApproval] {
        let removed = pending
        pending.removeAll()
        return removed
    }
}

enum PermissionPromptContent {
    // MARK: - Properties

    static let categoryID = "neara.approval"
    static let allowActionID = "neara.allow"
    static let denyActionID = "neara.deny"
    static let approvalIDUserInfoKey = "requestID"
    static let connectionIDUserInfoKey = "connectionID"

    // MARK: - Methods

    static func title(for approval: PendingApproval) -> String {
        switch approval.kind {
        case .session:
            return String(
                localized: "\(approval.deviceName) wants to use this Mac",
                comment: "The argument is the device's name.")
        case .permissionChange:
            return String(
                localized: "\(approval.deviceName) wants more access",
                comment: "The argument is the device's name.")
        }
    }

    static func capabilityNames(for capabilities: SessionCapabilities) -> [String] {
        var names: [String] = []

        if capabilities.contains(.touchInput) {
            names.append(String(localized: "Touch", comment: "Session permission name."))
        }
        if capabilities.contains(.keyboardInput) {
            names.append(String(localized: "Keyboard", comment: "Session permission name."))
        }
        if capabilities.contains(.audioStreaming) {
            names.append(String(localized: "Audio", comment: "Session permission name."))
        }
        if capabilities.contains(.microphone) {
            names.append(String(localized: "Microphone", comment: "Session permission name."))
        }
        if capabilities.contains(.gamepad) {
            names.append(String(localized: "Game controller", comment: "Session permission name."))
        }
        if capabilities.contains(.clipboard) {
            names.append(String(localized: "Clipboard", comment: "Session permission name."))
        }
        if capabilities.contains(.fileTransfer) {
            names.append(String(localized: "File transfer", comment: "Session permission name."))
        }
        if capabilities.contains(.macUnlock) {
            names.append(String(localized: "Unlock Mac", comment: "Session permission name."))
        }

        return names
    }

    static func body(for approval: PendingApproval) -> String {
        capabilityNames(for: approval.extra).joined(separator: ", ")
    }

    static func userInfo(for approval: PendingApproval) -> [String: String] {
        [
            approvalIDUserInfoKey: approval.id.uuidString,
            connectionIDUserInfoKey: approval.connectionID.uuidString,
        ]
    }

    static func connectionID(from userInfo: [AnyHashable: Any]) -> UUID? {
        guard let raw = userInfo[connectionIDUserInfoKey] as? String else { return nil }

        return UUID(uuidString: raw)
    }

    static func answer(forActionID actionID: String, approval: PendingApproval) -> ApprovalAnswer? {
        switch actionID {
        case allowActionID: return .allow(approval.extra)
        case denyActionID: return .deny
        default: return nil
        }
    }
}
