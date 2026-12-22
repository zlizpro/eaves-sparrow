import AppKit
import Foundation
import UserNotifications

/// System notifications (Macast's `app_notify` via rumps): errors, port fallback, new version, 收到文件/消息。
/// Uses UNUserNotificationCenter; the user is asked for permission on first use.
enum Notifier {
    /// 点击通知后要打开的界面（放到 content.userInfo["eavesparrowTarget"]）
    enum Target: String {
        case inbox      // 收到文件 → 文件架 tab
        case shelf
        case cast       // 投屏面板
        case messages   // 消息窗
        case settings
        case home
    }

    static let targetKey = "eavesparrowTarget"

    static func notify(title: String, body: String, target: Target? = nil) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, err in
            guard granted else {
                Log.shared.info("notification skipped (not authorized: \(err?.localizedDescription ?? "denied")): \(title) — \(body)")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if let target { content.userInfo = [targetKey: target.rawValue] }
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

    /// 点击通知 → 打开对应功能
    @MainActor
    static func open(target: Target) {
        Log.shared.info("notification tap → \(target.rawValue)")
        NSApp.activate(ignoringOtherApps: true)
        switch target {
        case .messages:
            MessageWindowController.shared.show()
        case .settings:
            SettingsWindowController.shared.showWindow()
        case .cast:
            AppDelegate.shared?.openNotch(view: .cast)
        case .inbox, .shelf:
            AppDelegate.shared?.openNotch(view: .shelf)
        case .home:
            AppDelegate.shared?.openNotch(view: .home)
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

    /// 点击通知：读 userInfo 里的 eavesparrowTarget → 打开对应界面
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let raw = response.notification.request.content.userInfo[Notifier.targetKey] as? String
        Log.shared.info("notification didReceive: target=\(raw ?? "nil") action=\(response.actionIdentifier)")
        if let raw, let target = Notifier.Target(rawValue: raw) {
            Task { @MainActor in Notifier.open(target: target) }
        }
        completionHandler()
    }
}
