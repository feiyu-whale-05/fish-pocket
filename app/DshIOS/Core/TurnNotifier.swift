import UIKit
import UserNotifications

/// 任务完成时提醒: when a turn ends while the app is not on screen, a local notification says so.
/// Posted from the same place the list marks a session as finished unnoticed (`completionUnread`),
/// so a conversation the user is looking at never notifies, and a Bot's own chat only when it is
/// not the one on screen.
enum TurnNotifier {
    /// 设置 → 通知 → 任务完成时提醒; on unless the user turned it off.
    static let settingKey = "dsh.notifyOnFinish"

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    @MainActor
    static func finished(_ session: SessionSummary?) {
        guard enabled, UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        let title = session?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        content.title = title.isEmpty ? String(localized: "任务已完成") : title
        content.body = String(localized: "这一轮已经跑完了")
        content.sound = .default
        if let id = session?.id { content.userInfo = ["sessionId": id] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "turn-finished-\(UUID().uuidString)",
            content: content,
            trigger: nil
        ))
    }

    /// The off switch turns the permission request with it: nothing here asks before the user
    /// asked for the feature.
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}
