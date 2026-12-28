//
//  MessAutoDefaults.swift
//  eavesparrow
//
//  验证码（MessAuto 复刻）的 Defaults 键 + 默认关键词/正则（解析已迁插件 feature-messauto）。
//

import Defaults
import Foundation
import SQLite3

/// 完全磁盘访问探测（原 MessagesMonitor.isReadable；MessagesMonitor 已迁插件 feature-messauto）
enum MessAutoProbe {
    /// 能否只读打开 chat.db 并查 message 表
    static func messagesDBReadable() -> Bool {
        let path = NSHomeDirectory() + "/Library/Messages/chat.db"
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return false
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let ok = sqlite3_prepare_v2(db, "SELECT 1 FROM message LIMIT 1;", -1, &stmt, nil) == SQLITE_OK
        if stmt != nil { sqlite3_finalize(stmt) }
        return ok
    }
}

/// 默认关键词 / 正则（原 CodeParser.defaultKeywords/defaultRegex；插件侧同值，宿主只作 Defaults 默认值与「恢复默认」用）
enum MessAutoDefaults {
    static let defaultKeywords: [String] = [
        "验证码", "校验码", "验证代码", "动态密码", "动态码", "安全码", "确认码", "登录码", "激活码",
        "verification code", "verify code", "captcha code", "confirmation code", "authentication code",
        "one-time code", "one time code", "passcode", "otp",
        "验证", "代码", "verification", "captcha", "code", "인증",
    ]
    static let defaultRegex = #"(?=[a-zA-Z0-9-]*[0-9])[a-zA-Z0-9-]{4,8}"#
}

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
    static let messAutoKeywords = Key<[String]>("messAutoKeywords", default: MessAutoDefaults.defaultKeywords)
    static let messAutoRegex = Key<String>("messAutoRegex", default: MessAutoDefaults.defaultRegex)
}
