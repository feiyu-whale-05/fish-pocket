import UserNotifications

/// 主屏幕图标上的数字: what still waits on the user, the same numbers the tab bar shows, so the
/// phone can say it without the app being open. 设置 keeps an off switch; nothing here asks for a
/// permission of its own — badges follow the notification settings the app already has.
enum IconBadge {
    /// 设置 → 主屏幕图标 → 图标角标; on unless the user turned it off.
    static let settingKey = "dsh.iconBadge"

    /// Mirrors `HomeBadges`. Zero clears the badge: a badge of 0 is no badge.
    @MainActor
    static func update(waiting: Int, botPending: Int, enabled: Bool) {
        let count = enabled ? max(0, waiting + botPending) : 0
        UNUserNotificationCenter.current().setBadgeCount(count)
    }
}
