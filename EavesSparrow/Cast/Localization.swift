import Defaults
import Foundation

/// Tiny two-language helper (简体中文 / English).
/// The UI language follows `settings.language` (system | zh | en); "system" resolves from
/// the user's preferred languages. Views re-render when `settings` changes, so `t()` is
/// evaluated again with the new language.
enum L {
    static var current: String {
        // 优先跟随主 App 的语言设置（设置 → 通用 → 语言）
        let appLang = Defaults[.appLanguage]
        if appLang != LanguageManager.systemValue && !appLang.isEmpty {
            return LanguageManager.effectiveCode.hasPrefix("zh") ? "zh" : "en"
        }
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

/// App display name: 檐雀 / Eaves Sparrow (follows the UI language).
enum AppIdentity {
    static let zhName = "檐雀"
    static let enName = "Eaves Sparrow"
    static var name: String { L.t(zhName, enName) }
}
