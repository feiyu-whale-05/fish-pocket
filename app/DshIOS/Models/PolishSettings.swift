import Foundation

/// 设置 → 润色模型: which model rewrites a draft in the composer. Unset follows the global default
/// (the model new conversations start on), so the common case needs no setting at all.
enum PolishSettings {
    private static let key = "dsh.polishModel"

    /// `provider|model|effort`, the effort empty when none was picked.
    static var model: (provider: String, model: String, effort: String?)? {
        get {
            let parts = (UserDefaults.standard.string(forKey: key) ?? "").split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return (parts[0], parts[1], parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil)
        }
        set {
            guard let value = newValue else { UserDefaults.standard.removeObject(forKey: key); return }
            UserDefaults.standard.set([value.provider, value.model, value.effort ?? ""].joined(separator: "|"), forKey: key)
        }
    }

    /// What the settings row shows: the chosen model, or that the default is followed.
    static var summary: String {
        guard let model else { return String(localized: "跟随默认模型") }
        return "\(model.provider)/\(model.model)"
    }
}

/// What 润色 reports when the engine refuses the request or the model returns nothing.
struct PolishFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
