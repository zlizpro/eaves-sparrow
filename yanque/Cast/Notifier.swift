import Foundation
import UserNotifications

/// System notifications (Macast's `app_notify` via rumps): errors, port fallback, new version.
/// Uses UNUserNotificationCenter; the user is asked for permission on first use.
enum Notifier {
    static func notify(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, err in
            guard granted else {
                Log.shared.info("notification skipped (not authorized: \(err?.localizedDescription ?? "denied")): \(title) — \(body)")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(req) { error in
                if let error = error {
                    Log.shared.error("notification add failed: \(error.localizedDescription)")
                } else {
                    Log.shared.info("notification shown: \(title) — \(body)")
                }
            }
        }
    }
}

/// Show banners while the app is in the foreground too (LSUIElement app is "active" when clicked).
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
