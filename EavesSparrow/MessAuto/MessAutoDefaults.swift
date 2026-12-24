//
//  MessAutoDefaults.swift
//  eavesparrow
//
//  验证码插件（MessAuto 复刻）的 Defaults 键。
//

import Defaults
import Foundation

extension Defaults.Keys {
    // MARK: 验证码（MessAuto）

    /// 总开关（默认关；关着不监听、不探测）
    static let messAutoEnabled = Key<Bool>("messAutoEnabled", default: false)
    /// 检测到验证码后自动按 ⌘V 粘贴
    static let messAutoAutoPaste = Key<Bool>("messAutoAutoPaste", default: false)
    /// 粘贴或输入后自动按 Return
    static let messAutoAutoEnter = Key<Bool>("messAutoAutoEnter", default: false)
    /// 逐字键入验证码，不占用剪贴板
    static let messAutoDirectInput = Key<Bool>("messAutoDirectInput", default: false)
    /// 在光标旁弹出验证码小窗（开启时不自动粘贴）
    static let messAutoFloatingWindow = Key<Bool>("messAutoFloatingWindow", default: true)
    static let messAutoListenMessages = Key<Bool>("messAutoListenMessages", default: true)
    static let messAutoListenMail = Key<Bool>("messAutoListenMail", default: true)
    static let messAutoListenNotifications = Key<Bool>("messAutoListenNotifications", default: true)
    static let messAutoKeywords = Key<[String]>("messAutoKeywords", default: CodeParser.defaultKeywords)
    static let messAutoRegex = Key<String>("messAutoRegex", default: CodeParser.defaultRegex)
}
