import Foundation
import UserNotifications

/// Thin wrapper around local notifications, used to tell you when keep-awake
/// switched itself off (timer, bedtime, or battery).
///
/// Guarded so it never crashes when run unbundled (`swift run`), where there's
/// no bundle identifier for the notification system to attach to.
enum Notifier {
    private static var isBundled: Bool { Bundle.main.bundleIdentifier != nil }

    static func requestAuthorization() {
        guard isBundled else { return }
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        guard isBundled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
