import Foundation
import FlowQuotaCore
import UserNotifications

/// macOS 14+, Swift 6. Native UserNotifications delivery belongs to the signed app identity.
/// Apple API references: UNUserNotificationCenter.add(_:withCompletionHandler:),
/// UNNotificationRequest.identifier, and UNUserNotificationCenterDelegate.willPresent.
/// https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app
@MainActor struct SystemReminderScheduler: ReminderNotificationScheduling {
    func authorizationStatus() async throws -> UNAuthorizationStatus {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else {
            throw SchedulingError.appBundleRequired
        }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func schedule(_ notification: ReminderNotification) async throws {
        try await UNUserNotificationCenter.current().add(Self.request(for: notification))
    }

    func schedule(_ alert: TrafficAlertEvent) async throws {
        try await UNUserNotificationCenter.current().add(Self.request(for: alert))
    }

    static func request(for alert: TrafficAlertEvent) -> UNNotificationRequest {
        let copy = TrafficAlertNotificationFormatter.format(alert)
        let content = UNMutableNotificationContent()
        content.title = copy.title
        content.subtitle = copy.subtitle
        content.body = copy.body
        content.userInfo = NotificationRoute.userInfo(for: alert)
        content.sound = .default
        return UNNotificationRequest(identifier: "flowquota:traffic:\(alert.id)", content: content, trigger: nil)
    }

    static func request(for notification: ReminderNotification) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        // `.blocked` is a legacy persistence key. This app only reports threshold crossings.
        content.title = "\(notification.key.category.title) · " + (notification.key.kind == .blocked ? "已达到每日提醒阈值" : "接近每日提醒阈值")
        content.subtitle = "\(notification.appName) \(UsageFormatter.bytes(notification.usedBytes))"
        content.body = "\(notification.appName)：今日\(notification.key.category.title)观测用量 \(UsageFormatter.bytes(notification.usedBytes))，提醒阈值 \(UsageFormatter.bytes(notification.limitBytes))。仅作提醒，连接继续。"
        content.userInfo = NotificationRoute.userInfo(for: notification)
        content.sound = .default
        // Apple replaces a still-pending request with the same identifier. A crash between
        // scheduling and durable ACK may nevertheless present again; no exactly-once promise.
        return UNNotificationRequest(identifier: notification.id, content: content, trigger: nil)
    }

    private enum SchedulingError: LocalizedError {
        case appBundleRequired
        var errorDescription: String? { "通知需要完整的 Flow Quota.app，请从应用包启动。" }
    }
}

/// Retained by AppDelegate: foreground panels should receive the same real threshold alerts,
/// and tapping a delivered notification opens the corresponding category and page.
final class ReminderPresentationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let onOpen: (@MainActor @Sendable (NotificationDestination) -> Void)?

    init(onOpen: (@MainActor @Sendable (NotificationDestination) -> Void)? = nil) {
        self.onOpen = onOpen
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let onOpen,
              let destination = NotificationRoute.destination(
                  userInfo: response.notification.request.content.userInfo,
                  identifier: response.notification.request.identifier) else { return }
        Task { @MainActor in onOpen(destination) }
    }
}
