//
//  PermissionPromptNotifier.swift
//  neara Server
//
//  Created by Helloyunho on 12/4/26.
//

import AppKit
import Foundation
import UserNotifications
import os

@MainActor final class PermissionPromptNotifier: NSObject, UNUserNotificationCenterDelegate {
    // MARK: - Private Properties

    nonisolated private static let requestIDKey = "requestID"
    nonisolated private static let connectionIDKey = "connectionID"
    nonisolated private static let notificationIdentifierPrefix = "neara.approval."

    private var postedApprovals: [UUID: PendingApproval] = [:]
    private var categoryRegistered = false

    // MARK: - Private Methods

    private static func notificationIdentifier(for id: UUID) -> String {
        "\(notificationIdentifierPrefix)\(id.uuidString)"
    }

    nonisolated private static func approvalIDString(fromNotificationIdentifier identifier: String)
        -> String?
    {
        guard identifier.hasPrefix(notificationIdentifierPrefix) else { return nil }

        return String(identifier.dropFirst(notificationIdentifierPrefix.count))
    }

    private func handleResponse(
        actionIdentifier: String, requestIDString: String?, connectionIDString: String?
    ) {
        guard let requestIDString, let requestID = UUID(uuidString: requestIDString),
            let approval = postedApprovals[requestID]
        else { return }

        if let connectionIDString {
            guard let connectionID = UUID(uuidString: connectionIDString),
                connectionID == approval.connectionID
            else { return }
        }

        if let answer = PermissionPromptContent.answer(
            forActionID: actionIdentifier, approval: approval)
        {
            postedApprovals.removeValue(forKey: requestID)
            onAnswer(requestID, approval.connectionID, answer)
            return
        }

        if actionIdentifier == UNNotificationDefaultActionIdentifier {
            NSApp?.activate(ignoringOtherApps: true)
        }
    }

    private func registerCategory(on center: UNUserNotificationCenter) {
        let allowAction = UNNotificationAction(
            identifier: PermissionPromptContent.allowActionID, title: String(localized: "Allow"),
            options: [])
        let denyAction = UNNotificationAction(
            identifier: PermissionPromptContent.denyActionID, title: String(localized: "Deny"),
            options: [.destructive]
        )
        let category = UNNotificationCategory(
            identifier: PermissionPromptContent.categoryID, actions: [allowAction, denyAction],
            intentIdentifiers: [], options: [])

        center.setNotificationCategories([category])
        categoryRegistered = true
    }

    // MARK: - Properties

    var onAnswer: (UUID, UUID, ApprovalAnswer) -> Void = { _, _, _ in }

    // MARK: - Methods

    func configureDelegate() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        registerCategory(on: center)
    }

    func post(_ approval: PendingApproval) {
        postedApprovals[approval.id] = approval

        guard Bundle.main.bundleURL.pathExtension == "app" else { return }

        Task { @MainActor [weak self] in
            guard let self else { return }

            let center = UNUserNotificationCenter.current()
            if !self.categoryRegistered { self.registerCategory(on: center) }

            do {
                let settings = await center.notificationSettings()
                let authorized: Bool

                switch settings.authorizationStatus {
                case .authorized, .provisional: authorized = true

                case .notDetermined:
                    authorized = try await center.requestAuthorization(options: [.alert, .sound])

                default: authorized = false
                }

                guard authorized else {
                    NearaLog.app.warning(
                        "Notification authorization not granted; relying on approval panel")
                    return
                }

                guard self.postedApprovals[approval.id] != nil else { return }

                let content = UNMutableNotificationContent()
                content.title = PermissionPromptContent.title(for: approval)
                content.body = PermissionPromptContent.body(for: approval)
                content.categoryIdentifier = PermissionPromptContent.categoryID
                content.sound = .default
                content.userInfo = PermissionPromptContent.userInfo(for: approval)

                let request = UNNotificationRequest(
                    identifier: Self.notificationIdentifier(for: approval.id), content: content,
                    trigger: nil)

                try await center.add(request)
            } catch {
                NearaLog.app.error(
                    "Failed to post permission prompt: \(String(describing: error), privacy: .public)"
                )
            }
        }
    }

    func remove(id: UUID) {
        postedApprovals.removeValue(forKey: id)

        guard Bundle.main.bundleURL.pathExtension == "app" else { return }

        let identifier = Self.notificationIdentifier(for: id)
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let actionID = response.actionIdentifier
        let userInfo = response.notification.request.content.userInfo
        let requestIDString =
            (userInfo[Self.requestIDKey] as? String)
            ?? Self.approvalIDString(
                fromNotificationIdentifier: response.notification.request.identifier)
        let connectionIDString = userInfo[Self.connectionIDKey] as? String

        await MainActor.run {
            self.handleResponse(
                actionIdentifier: actionID, requestIDString: requestIDString,
                connectionIDString: connectionIDString)
        }
    }
}
