//
//  FeatureKitHost.swift
//  EavesSparrow
//
//  M3: 特性插件（feature-notes / feature-todo / feature-clipboard）宿主侧运行时。
//  - FeatureKitHost（MacPluginKit）的缓存/失效重建（dlopen 一次）
//  - hostJSON 装配：dataDir / configPath / locale
//  - config.json 写入（从 Defaults 取配置；插件每次调用现读）
//  - 同步 JSON 调用 call(kind, request)
//

import Foundation
import Defaults

final class FeatureRuntime {
    static let shared = FeatureRuntime()
    private var hosts: [PluginKind: FeatureKitHost] = [:]
    private let lock = NSLock()
    /// 每个插件一把调用锁：同一插件的 call 串行化（插件内核非线程安全）
    private var callLocks: [PluginKind: NSLock] = [:]
    private let fm = FileManager.default

    private init() {}

    private func callLock(for kind: PluginKind) -> NSLock {
        lock.lock(); defer { lock.unlock() }
        if let l = callLocks[kind] { return l }
        let l = NSLock()
        callLocks[kind] = l
        return l
    }

    var appSupport: URL {
        fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/EavesSparrow", isDirectory: true)
    }

    /// 各特性插件的数据目录（与抽取前数据位置完全一致 → 零迁移）
    func dataDir(for kind: PluginKind) -> URL {
        switch kind {
        case .featureNotes: return appSupport.appendingPathComponent("Notes", isDirectory: true)
        case .featureTodo: return appSupport.appendingPathComponent("Todo", isDirectory: true)
        case .featureClipboard: return appSupport.appendingPathComponent("Clipboard", isDirectory: true)
        case .featureMessauto: return appSupport.appendingPathComponent("MessAuto", isDirectory: true)
        default: return appSupport.appendingPathComponent(kind.rawValue, isDirectory: true)
        }
    }

    func configPath(for kind: PluginKind) -> URL {
        PluginStore.shared.dir(for: kind).appendingPathComponent("config.json")
    }

    private func hostJSON(for kind: PluginKind) -> String {
        let obj: [String: Any] = [
            "dataDir": dataDir(for: kind).path,
            "configPath": configPath(for: kind).path,
            "locale": L.current,
        ]
        if let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) { return s }
        return "{}"
    }

    // MARK: - host lifecycle

    func invalidate(_ kind: PluginKind) {
        // 先等该插件在途调用结束，再 unload（避免 dlclose 撞上正在进行的 call）
        let cl = callLock(for: kind)
        cl.lock(); defer { cl.unlock() }
        lock.lock(); defer { lock.unlock() }
        if let h = hosts.removeValue(forKey: kind) { h.unload() }
    }

    func invalidateAll() {
        for k in PluginKind.featureKinds { invalidate(k) }
    }

    private func host(for kind: PluginKind) -> FeatureKitHost? {
        lock.lock(); defer { lock.unlock() }
        if let h = hosts[kind] { return h }
        guard PluginStore.shared.isInstalled(kind) else { return nil }
        syncConfig(kind)
        do {
            let h = try FeatureKitHost.load(kind: kind, hostJSON: hostJSON(for: kind))
            hosts[kind] = h
            return h
        } catch {
            Log.shared.error("feature host load \(kind.rawValue) failed: \(error)")
            return nil
        }
    }

    func isAvailable(_ kind: PluginKind) -> Bool { host(for: kind) != nil }

    @discardableResult
    func call(_ kind: PluginKind, _ request: [String: Any]) -> [String: Any]? {
        // 同一插件的 call 串行化（同一时刻只允许一个调用进插件 ctx）
        let cl = callLock(for: kind)
        cl.lock(); defer { cl.unlock() }
        guard let h = host(for: kind) else { return nil }
        guard let d = try? JSONSerialization.data(withJSONObject: request),
              let s = String(data: d, encoding: .utf8) else { return nil }
        do {
            let out = try h.call(s)
            guard let od = out.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: od) as? [String: Any] else { return nil }
            return obj
        } catch {
            Log.shared.error("feature call \(kind.rawValue) \(request["op"] ?? "") failed: \(error)")
            return nil
        }
    }

    // MARK: - config.json（宿主写，插件每次调用现读）

    func syncConfig(_ kind: PluginKind) {
        switch kind {
        case .featureNotes: writeNotesConfig()
        case .featureClipboard: writeClipboardConfig()
        case .featureMessauto: writeMessautoConfig()
        default: break
        }
    }

    private func writeConfigFile(_ kind: PluginKind, _ obj: [String: Any]) {
        let url = configPath(for: kind)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: url, options: .atomic)
        }
    }

    func writeNotesConfig() {
        var obj: [String: Any] = [
            "syncToNotes": Defaults[.notesSyncToNotesApp],
            "folderName": Defaults[.notesFolderName],
        ]
        if Defaults[.notesAIEnabled] {
            let provider = Defaults[.notesAIProvider]
            let base = Defaults[.notesAIBaseURL].trimmingCharacters(in: .whitespacesAndNewlines)
            let model = Defaults[.notesAIModel].trimmingCharacters(in: .whitespacesAndNewlines)
            var ai: [String: Any] = ["provider": provider]
            if !base.isEmpty { ai["baseURL"] = base } else if let def = Self.defaultAIBase[provider] { ai["baseURL"] = def }
            if !model.isEmpty { ai["model"] = model } else if let def = Self.defaultAIModel[provider] { ai["model"] = def }
            obj["ai"] = ai
        }
        writeConfigFile(.featureNotes, obj)
    }

    func writeClipboardConfig() {
        let obj: [String: Any] = [
            "captureEnabled": Defaults[.clipboardCaptureEnabled],
            "captureImages": Defaults[.clipboardCaptureImages],
            "captureFiles": Defaults[.clipboardCaptureFiles],
            "maxItems": Defaults[.clipboardMaxItems],
            "sortBy": Defaults[.clipboardSortBy],
            "ignoredApps": Defaults[.clipboardIgnoredApps],
            "onlyListedApps": Defaults[.clipboardOnlyListedApps],
            "ignoreRegexps": Defaults[.clipboardIgnoreRegexps],
            "ignoreUniversal": Defaults[.clipboardIgnoreUniversal],
        ]
        writeConfigFile(.featureClipboard, obj)
    }

    /// P2-1：验证码插件配置（keywords/regex/开关；插件 `apply` 时现读）
    func writeMessautoConfig() {
        let obj: [String: Any] = [
            "enabled": Defaults[.messAutoEnabled],
            "listenMessages": Defaults[.messAutoListenMessages],
            "listenMail": Defaults[.messAutoListenMail],
            "listenNotifications": Defaults[.messAutoListenNotifications],
            "keywords": Defaults[.messAutoKeywords],
            "regex": Defaults[.messAutoRegex],
        ]
        writeConfigFile(.featureMessauto, obj)
    }

    // MARK: - AI provider 默认值（仅填空值）

    static let aiProviders: [(id: String, name: String)] = [
        ("ollama", "Ollama（本地）"),
        ("openai", "OpenAI"),
        ("deepseek", "DeepSeek"),
        ("dashscope", "通义千问（Qwen）"),
        ("moonshot", "Moonshot"),
        ("zhipu", "智谱 BigModel"),
        ("hunyuan", "腾讯混元"),
        ("ark", "火山方舟"),
        ("anthropic", "Anthropic"),
        ("custom", "自定义 OpenAI 兼容"),
    ]

    static let defaultAIBase: [String: String] = [
        "ollama": "http://127.0.0.1:11434",
        "openai": "https://api.openai.com/v1",
        "deepseek": "https://api.deepseek.com/v1",
        "dashscope": "https://dashscope.aliyuncs.com/compatible-mode/v1",
        "moonshot": "https://api.moonshot.cn/v1",
        "zhipu": "https://open.bigmodel.cn/api/paas/v4",
        "hunyuan": "https://api.hunyuan.cloud.tencent.com/v1",
        "ark": "https://ark.cn-beijing.volces.com/api/v3",
        "anthropic": "https://api.anthropic.com",
    ]

    static let defaultAIModel: [String: String] = [
        "ollama": "dolphin-mistral:latest",
        "openai": "gpt-4o-mini",
        "deepseek": "deepseek-chat",
        "dashscope": "qwen-plus",
        "moonshot": "kimi-k2-0711-preview",
        "zhipu": "glm-4-flash",
        "hunyuan": "hunyuan-turbos-latest",
        "ark": "doubao-seed-1-6-250615",
        "anthropic": "claude-sonnet-4-5",
    ]
}

/// F-08 首次引导横幅：版本跳变后一次性展示（Defaults 记录已展示版本；首次安装走欢迎页不叠加）
enum FeatureOnboarding {
    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    static var bannerVisible: Bool {
        if UserDefaults.standard.bool(forKey: "firstLaunch") { return false }
        return Defaults[.featureBannerSeenVersion] != currentVersion
    }

    static func dismiss() {
        Defaults[.featureBannerSeenVersion] = currentVersion
    }
}
