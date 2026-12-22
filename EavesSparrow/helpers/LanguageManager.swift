//
//  LanguageManager.swift
//  eavesparrow
//
//  语言设置：跟随系统 / 手动选择。手动选择写入 AppleLanguages，
//  重启后系统按所选语言加载 Localizable.xcstrings 与 InfoPlist.strings。
//

import Defaults
import Foundation

enum LanguageManager {
    /// 跟随系统语言
    static let systemValue = "system"

    struct Language: Identifiable {
        let code: String
        let name: String
        var id: String { code }
    }

    /// 与 Localizable.xcstrings 的翻译语言一一对应（按语言自名显示）
    static let available: [Language] = [
        Language(code: "en", name: "English"),
        Language(code: "en-GB", name: "English (UK)"),
        Language(code: "zh-Hans", name: "简体中文"),
        Language(code: "ar", name: "العربية"),
        Language(code: "cs", name: "Čeština"),
        Language(code: "de", name: "Deutsch"),
        Language(code: "es", name: "Español"),
        Language(code: "fr", name: "Français"),
        Language(code: "hu", name: "Magyar"),
        Language(code: "it", name: "Italiano"),
        Language(code: "ko", name: "한국어"),
        Language(code: "pl", name: "Polski"),
        Language(code: "pt-BR", name: "Português (Brasil)"),
        Language(code: "ru", name: "Русский"),
        Language(code: "tr", name: "Türkçe"),
        Language(code: "uk", name: "Українська"),
    ]

    /// 启动时调用（App.init / applicationWillFinishLaunching）：
    /// 手动语言写入 AppleLanguages；跟随系统则清掉覆盖。
    static func applyStoredLanguage() {
        let choice = Defaults[.appLanguage]
        if choice == systemValue || choice.isEmpty {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.set([choice], forKey: "AppleLanguages")
        }
    }

    /// 当前生效语言代码
    static var effectiveCode: String {
        let stored = Defaults[.appLanguage]
        if stored != systemValue && !stored.isEmpty { return stored }
        return Bundle.main.preferredLocalizations.first ?? "en"
    }
}
