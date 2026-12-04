import Foundation

/// 设置 → 打开时: where a cold launch lands, and whether opening a conversation hands it the
/// sidebar's room. Both are layout decisions — the settings page writes them, `MainView` reads
/// them where it lays the app out — so they live in one place rather than in each side.
enum LaunchSettings {
    /// 打开 App 时: back where the last launch left off, or on an empty conversation.
    enum Place: String, CaseIterable, Identifiable {
        case last
        case new

        var id: String { rawValue }
    }

    private static let placeKey = "dsh.launchPlace"
    private static let collapseKey = "dsh.collapseSidebarOnOpen"

    /// 回到上次所在 unless asked otherwise; the last place is written either way, so switching
    /// back finds it still there.
    static var place: Place {
        get { UserDefaults.standard.string(forKey: placeKey).flatMap(Place.init(rawValue:)) ?? .last }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: placeKey) }
    }

    /// Off by default: the list stays beside the conversation as it always has.
    static var collapsesSidebar: Bool {
        get { UserDefaults.standard.bool(forKey: collapseKey) }
        set { UserDefaults.standard.set(newValue, forKey: collapseKey) }
    }
}
