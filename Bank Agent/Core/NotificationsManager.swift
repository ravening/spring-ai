//
//  NotificationsManager.swift
//  Bank Agent
//
//  Local notification permission, app icon badge and notification tap handling.
//

import UIKit
import UserNotifications

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    var onOpenConversation: ((String) -> Void)?
    var onDeviceToken: ((String) -> Void)?

    private override init() {
        super.init()
    }

    func configure() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Requests alert/badge permission once and registers for remote push (best effort —
    /// polling the backend inbox is the source of truth).
    func requestAuthorizationIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                guard granted else { return }
                DispatchQueue.main.async {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
        }
    }

    func updateBadge(_ count: Int) {
        let value = max(0, count)
        UNUserNotificationCenter.current().setBadgeCount(value) { _ in }
    }

    func clearBadge() {
        updateBadge(0)
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Foreground presentations are suppressed: the in-app popup banner is shown instead.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        if let conversationId = info["conversationId"] as? String, !conversationId.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.onOpenConversation?(conversationId)
            }
        }
        completionHandler()
    }
}
