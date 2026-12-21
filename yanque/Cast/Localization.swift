import Foundation

/// Tiny two-language helper (简体中文 / English).
/// The UI language follows `settings.language` (system | zh | en); "system" resolves from
/// the user's preferred languages. Views re-render when `settings` changes, so `t()` is
/// evaluated again with the new language.
enum L {
    static var current: String {
        switch SettingsStore.shared.settings.language {
        case "zh": return "zh"
        case "en": return "en"
        default:
            let lang = Locale.preferredLanguages.first ?? "en"
            return lang.hasPrefix("zh") ? "zh" : "en"
        }
    }

    static func t(_ zh: String, _ en: String) -> String {
        current == "zh" ? zh : en
    }
}

/// App display name: English "Macast Next", Chinese "幕投" (follows the UI language).
enum AppIdentity {
    static let zhName = "檐雀"
    static let enName = "Eaves Sparrow"
    static var name: String { L.t(zhName, enName) }
}
