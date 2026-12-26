//
//  LiveService.swift
//  eavesparrow
//
//  电视直播插件（live）：调 eaves-live CLI 自动发现/验证直播源，读取 channels.json 给
//  LiveWindow 展示播放；管理 sources.json（内置源 + 用户自定义源）。
//  数据目录：~/Library/Application Support/EavesSparrow/Live/
//    sources.json  — {"sources":[{"name","url","enabled"}]}
//    channels.json — 由 eaves-live update 写出（验证过的频道 + 多路备用源）
//

import Foundation
import Combine

struct LiveSourceConfig: Codable, Identifiable, Hashable, Sendable {
    var name: String
    var url: String
    var enabled: Bool?
    // 自动发现/官方目录元数据（可选，兼容旧 sources.json）
    var auto: Bool?
    var autoKind: String?
    var discoveredAt: Int?
    var lastHits: Int?
    var failures: Int?
    var id: String { url }
    var isEnabled: Bool { enabled ?? true }
    var isCatalog: Bool { autoKind == "catalog" }
    var isDiscovered: Bool { auto == true && autoKind != "catalog" }
    var isAutoFailed: Bool { auto == true && !isEnabled && (failures ?? 0) >= 2 }
}

struct LiveChannelSource: Codable, Hashable, Sendable {
    var url: String
    var ok: Bool
    var ms: Int?
    var height: Int?
    var codec: String?
}

struct LiveChannel: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let group: String
    let logo: String?
    let sources: [LiveChannelSource]
    var bestURL: String? { sources.first(where: { $0.ok })?.url ?? sources.first?.url }
    var allURLs: [String] { sources.map(\.url) }
}

private struct LiveSourcesFile: Codable {
    var sources: [LiveSourceConfig]
    var ignoredUrls: [String]?
    var lastDiscoverAt: Int?
    var lastDiscoverAdded: Int?
    var lastDiscoverSkipped: Int?
}
private struct LiveChannelsFile: Codable {
    var updatedAt: Int
    var elapsedSec: Int?
    var totalCandidates: Int?
    var channels: [LiveChannel]
}

@MainActor
final class LiveService: ObservableObject {
    static let shared = LiveService()

    @Published private(set) var channels: [LiveChannel] = []
    @Published private(set) var updatedAt: Date?
    @Published private(set) var updating = false
    @Published private(set) var progressText = ""
    /// 上一次更新结果的提示（失败/保留旧列表/异常偏少时显示给用户）
    @Published private(set) var resultNotice: String?
    @Published var sources: [LiveSourceConfig] = []
    @Published private(set) var discovering = false
    @Published private(set) var discoverText = ""
    /// 寻找新源失败时的可读错误（旧版插件 / 未安装 / 退出码非 0）
    @Published private(set) var discoverError: String?
    private var discoverDiagnostic = ""
    @Published private(set) var lastDiscoverAt: Date?
    @Published private(set) var lastDiscoverAdded = 0
    @Published private(set) var lastDiscoverSkipped = 0
    private var ignoredURLs: [String] = []
    private var lastDiscoverAtEpoch: Int?

    let dataDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/EavesSparrow/Live", isDirectory: true)
    var sourcesURL: URL { dataDir.appendingPathComponent("sources.json") }
    var channelsURL: URL { dataDir.appendingPathComponent("channels.json") }
    /// 更新前备份的上一次 channels.json（新结果为空时用来恢复）
    private var backupChannelsURL: URL { dataDir.appendingPathComponent("channels.json.bak") }

    private var updateProc: Process?
    private var discoverProc: Process?
    private var autoUpdateTried = false

    /// 只含 iptv-org 三个源的老默认（实测仅约 3 个央视/0 个卫视）
    static let legacyDefaultSources: [(String, String)] = [
        ("iptv-org 中国", "https://iptv-org.github.io/iptv/countries/cn.m3u"),
        ("iptv-org 香港", "https://iptv-org.github.io/iptv/countries/hk.m3u"),
        ("iptv-org 台湾", "https://iptv-org.github.io/iptv/countries/tw.m3u"),
        ("YanG-1989 Gather", "https://raw.githubusercontent.com/YanG-1989/m3u/main/Gather.m3u"),
        ("vbskycn iptv4", "https://raw.githubusercontent.com/vbskycn/iptv/master/tv/iptv4.m3u"),
        ("Kimentanm aptv", "https://raw.githubusercontent.com/Kimentanm/aptv/master/m3u/iptv.m3u"),
    ]
    /// 新默认：补上 best-fan 的 cn_all_status 源（镜像 + 原始地址互为备份），
    /// 实测央视 20 个 / 卫视 34 个 / 共约 100 频道。
    static let defaultSources: [(String, String)] = legacyDefaultSources + [
        ("best-fan 直播源（镜像）", "https://gh.bravetimes.cn/https://raw.githubusercontent.com/best-fan/iptv-sources/master/cn_all_status.m3u8"),
        ("best-fan 直播源", "https://raw.githubusercontent.com/best-fan/iptv-sources/master/cn_all_status.m3u8"),
    ]

    private init() {
        loadSources()
        loadChannels()
    }

    // MARK: - data

    private func ensureDir() {
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    }

    func loadSources() {
        ensureDir()
        if !FileManager.default.fileExists(atPath: sourcesURL.path) {
            migrateLegacyIfNeeded()
        }
        if let d = try? Data(contentsOf: sourcesURL),
           let f = try? JSONDecoder().decode(LiveSourcesFile.self, from: d) {
            ignoredURLs = f.ignoredUrls ?? []
            lastDiscoverAtEpoch = f.lastDiscoverAt
            lastDiscoverAt = f.lastDiscoverAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            lastDiscoverAdded = f.lastDiscoverAdded ?? 0
            lastDiscoverSkipped = f.lastDiscoverSkipped ?? 0
            // 老默认订阅原样没改过的 → 升级到新默认（补 best-fan 源），
            // 否则保留用户自定义/开关。
            let oldURLs = Set(Self.legacyDefaultSources.map { $0.1 })
            let touched = f.sources.contains { $0.url.contains("best-fan/iptv-sources") || $0.url.contains("gh.bravetimes.cn") }
            if !touched && !f.sources.isEmpty && f.sources.allSatisfy({ oldURLs.contains($0.url) }) {
                sources = Self.defaultSources.map { LiveSourceConfig(name: $0.0, url: $0.1, enabled: true) }
                saveSources(sources)
                Log.shared.info("live: migrated old default sources → added best-fan source")
            } else {
                sources = f.sources
            }
        } else {
            ignoredURLs = []
            lastDiscoverAtEpoch = nil
            lastDiscoverAt = nil
            lastDiscoverAdded = 0
            lastDiscoverSkipped = 0
            sources = Self.defaultSources.map { LiveSourceConfig(name: $0.0, url: $0.1, enabled: true) }
            saveSources(sources)
        }
    }

    /// 旧的 Cast/live.m3u8（用户手填的直播列表）→ 迁移成一个本地自定义源。
    private func migrateLegacyIfNeeded() {
        let legacy = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast/live.m3u8")
        guard let text = try? String(contentsOf: legacy, encoding: .utf8) else { return }
        let hasChannels = text.components(separatedBy: .newlines).contains {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return t.lowercased().hasPrefix("http")
        }
        guard hasChannels else { return }
        let dst = dataDir.appendingPathComponent("legacy-live.m3u8")
        guard (try? text.write(to: dst, atomically: true, encoding: .utf8)) != nil else { return }
        var list = Self.defaultSources.map { LiveSourceConfig(name: $0.0, url: $0.1, enabled: true) }
        list.append(LiveSourceConfig(name: "旧版自定义直播列表", url: dst.path, enabled: true))
        saveSources(list)
        Log.shared.info("live: migrated legacy live.m3u8 → \(dst.path)")
    }

    func saveSources(_ list: [LiveSourceConfig]) {
        ensureDir()
        sources = list
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let f = LiveSourcesFile(sources: list,
                                ignoredUrls: ignoredURLs.isEmpty ? nil : ignoredURLs,
                                lastDiscoverAt: lastDiscoverAtEpoch,
                                lastDiscoverAdded: lastDiscoverAdded,
                                lastDiscoverSkipped: lastDiscoverSkipped)
        if let d = try? enc.encode(f) {
            try? d.write(to: sourcesURL, options: .atomic)
        }
    }

    func addSource(name: String, url: String) {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, !sources.contains(where: { $0.url == u }) else { return }
        ignoredURLs.removeAll { $0 == u }
        var list = sources
        let n = name.trimmingCharacters(in: .whitespaces)
        let fallback: String
        if u.lowercased().hasPrefix("http://") || u.lowercased().hasPrefix("https://") {
            fallback = URL(string: u)?.host ?? L.t("自定义源", "Custom source")
        } else {
            fallback = URL(fileURLWithPath: u).deletingPathExtension().lastPathComponent
        }
        list.append(LiveSourceConfig(name: n.isEmpty ? fallback : n, url: u, enabled: true))
        saveSources(list)
    }

    func removeSource(_ id: String) {
        if let src = sources.first(where: { $0.url == id }), src.auto == true, !ignoredURLs.contains(id) {
            ignoredURLs.append(id)
        }
        saveSources(sources.filter { $0.url != id })
    }

    func toggleSource(_ id: String) {
        saveSources(sources.map { s in
            var s = s
            if s.url == id { s.enabled = !(s.enabled ?? true) }
            return s
        })
    }

    func loadChannels() {
        guard let d = try? Data(contentsOf: channelsURL) else {
            channels = []
            updatedAt = nil
            return
        }
        do {
            let f = try JSONDecoder().decode(LiveChannelsFile.self, from: d)
            channels = f.channels
            updatedAt = Date(timeIntervalSince1970: TimeInterval(f.updatedAt))
        } catch {
            Log.shared.error("live: channels.json decode failed: \(error.localizedDescription)")
            channels = []
            updatedAt = nil
        }
    }

    var groupList: [String] {
        let order = ["央视", "卫视", "地方", "港澳台", "其他"]
        var seen = Set<String>()
        var out: [String] = []
        for g in channels.map(\.group) where !seen.contains(g) {
            seen.insert(g)
            out.append(g)
        }
        return out.sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
    }

    // MARK: - update (eaves-live CLI)

    var cliAvailable: Bool { FileManager.default.isExecutableFile(atPath: PluginStore.shared.liveBinaryURL.path) }

    /// 首次启动/打开窗口时：插件在、频道为空或超过 24 小时就后台更新一次。
    func autoUpdateIfNeeded() {
        guard !autoUpdateTried else { return }
        autoUpdateTried = true
        guard cliAvailable, AppModel.shared.settings.liveEnabled,
              AppModel.shared.settings.liveAutoUpdate else { return }
        let stale: Bool
        if let d = updatedAt {
            stale = Date().timeIntervalSince(d) > 24 * 3600
        } else {
            stale = true
        }
        if channels.isEmpty || stale {
            Log.shared.info("live: auto update (channels=\(channels.count) stale=\(stale) updatedAt=\(updatedAt.map { "\($0)" } ?? "nil"))")
            runUpdate()
        } else {
            Log.shared.info("live: channels fresh (\(channels.count)) — skip auto update")
        }
    }

    /// 距上次自动寻找新源是否已满 7 天（从未找过也算到期）
    func discoverDue() -> Bool {
        guard let d = lastDiscoverAt else { return true }
        return Date().timeIntervalSince(d) >= 7 * 86400
    }

    /// 用户点「更新直播源」/自动更新的入口：开了自动寻找且到期时先 discover 再 update。
    func runUpdate() {
        guard !updating, !discovering, cliAvailable else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await PluginInstaller.shared.ensureLivePluginReady()
            guard !self.updating, !self.discovering, self.cliAvailable else { return }
            if AppModel.shared.settings.liveAutoDiscover && self.discoverDue() {
                Log.shared.info("live: discover due before update")
                self.runDiscover { [weak self] in self?.performUpdate() }
            } else {
                self.performUpdate()
            }
        }
    }

    /// 只寻找新源（弹层「立即寻找新源」按钮）。
    func discoverNow() {
        guard !discovering, !updating else { return }
        runDiscover()
    }

    func runDiscover(completion: (() -> Void)? = nil) {
        guard !discovering, !updating else { completion?(); return }
        ensureDir()
        discovering = true
        discoverError = nil
        discoverDiagnostic = ""
        discoverText = L.t("正在准备直播插件…", "Preparing live plugin…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ready = await PluginInstaller.shared.ensureLivePluginReady()
            guard ready else {
                self.discovering = false
                self.discoverText = ""
                self.discoverError = L.t("未找到可用的电视直播插件（自动安装/更新失败），请到 设置 → 插件 更新「电视直播」插件后重试。",
                                         "Live TV plugin unavailable (auto install/update failed). Update the Live TV plugin in Settings → Plugins and try again.")
                Log.shared.error("live: live plugin not ready for discover")
                completion?()
                return
            }
            self.discoverText = L.t("正在寻找新源…", "Looking for new sources…")
            self.launchDiscoverProcess(completion: completion)
        }
    }

    private func launchDiscoverProcess(completion: (() -> Void)?) {
        let p = Process()
        p.executableURL = PluginStore.shared.liveBinaryURL
        p.arguments = ["discover", "--max-sources", "4", "--timeout", "8"]
        // 必须把 eaves-live 的数据目录指到本 App 的 Live 目录（与 update 一致），
        // 否则 discover 会去改檐雀目录的 sources.json
        var env = ProcessInfo.processInfo.environment
        env["EAVES_LIVE_DIR"] = dataDir.path
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        discoverProc = p

        final class Buffer: @unchecked Sendable {
            let lock = NSLock()
            var data = Data()
        }
        let buf = Buffer()
        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            buf.lock.lock()
            buf.data.append(d)
            var lines: [String] = []
            while let nl = buf.data.firstIndex(of: 0x0A) {
                let lineData = buf.data.subdata(in: 0..<nl)
                buf.data.removeSubrange(0...nl)
                if let s = String(data: lineData, encoding: .utf8) { lines.append(s) }
            }
            buf.lock.unlock()
            guard !lines.isEmpty else { return }
            Task { @MainActor in
                for l in lines { self?.handleDiscoverLine(l) }
            }
        }
        p.terminationHandler = { [weak self] proc in
            handle.readabilityHandler = nil
            let status = proc.terminationStatus
            Task { @MainActor in
                guard let self else { return }
                self.discovering = false
                self.discoverText = ""
                self.discoverProc = nil
                self.loadSources()
                if status != 0 {
                    self.discoverError = L.t("寻找新源失败（直播插件退出码 \(status)）。可到 设置 → 插件 更新「电视直播」插件后重试；详情见日志。",
                                             "Source discovery failed (live plugin exit code \(status)). Try updating the Live TV plugin in Settings → Plugins; see logs for details.")
                    Log.shared.error("live: discover failed status=\(status) output=\(self.discoverDiagnostic)")
                } else {
                    self.discoverError = nil
                    Log.shared.info("live: discover finished status=\(status) added=\(self.lastDiscoverAdded) skipped=\(self.lastDiscoverSkipped) sources=\(self.sources.count)")
                }
                NotificationCenter.default.post(name: .liveChannelsUpdated, object: nil)
                completion?()
            }
        }
        do {
            try p.run()
        } catch {
            discovering = false
            discoverText = ""
            discoverProc = nil
            discoverError = L.t("无法启动直播插件：\(error.localizedDescription)", "Could not launch live plugin: \(error.localizedDescription)")
            Log.shared.error("live: failed to launch eaves-live discover: \(error.localizedDescription)")
            completion?()
        }
    }

    private func handleDiscoverLine(_ line: String) {
        if line.hasPrefix("DISCOVER catalog") {
            discoverText = L.t("检查精选源目录…", "Checking curated catalog…")
        } else if line.hasPrefix("DISCOVER github repos=") {
            discoverText = L.t("检查 GitHub 公开直播源…", "Checking public GitHub sources…")
        } else if line.hasPrefix("DISCOVER github ") {
            let rest = String(line.dropFirst("DISCOVER github ".count))
            if rest.contains("added") {
                discoverText = L.t("发现新源…", "Found a new source…")
            } else {
                discoverText = L.t("检查 GitHub 仓库 \(rest)", "Checking GitHub repo \(rest)")
            }
        } else if line.hasPrefix("WARN ") {
            Log.shared.info("live: \(line)")
            if discoverDiagnostic.count < 800 { discoverDiagnostic += line + "\n" }
        } else if !line.isEmpty {
            if discoverDiagnostic.count < 800 { discoverDiagnostic += line + "\n" }
            if line.hasPrefix("ERROR ") { Log.shared.info("live: \(line)") }
        }
    }

    private func performUpdate() {
        guard !updating, cliAvailable else { return }
        updating = true
        resultNotice = nil
        progressText = L.t("正在拉取直播源…", "Fetching sources…")
        // 先备份旧 channels.json：eaves-live 会整份覆盖写回，若这回网络/源站全挂
        // 拿到 0 个频道，不能把用户还能播的旧列表冲掉。
        if FileManager.default.fileExists(atPath: channelsURL.path) {
            try? FileManager.default.removeItem(at: backupChannelsURL)
            try? FileManager.default.copyItem(at: channelsURL, to: backupChannelsURL)
        }
        let previousCount = channels.count
        let p = Process()
        p.executableURL = PluginStore.shared.liveBinaryURL
        p.arguments = ["update", "--concurrency", "96", "--timeout", "3.5"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe   // 把 WARN/stderr 也接回来，方便提示源拉取失败
        updateProc = p

        final class Buffer: @unchecked Sendable {
            let lock = NSLock()
            var data = Data()
        }
        let buf = Buffer()
        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            buf.lock.lock()
            buf.data.append(d)
            var lines: [String] = []
            while let nl = buf.data.firstIndex(of: 0x0A) {
                let lineData = buf.data.subdata(in: 0..<nl)
                buf.data.removeSubrange(0...nl)
                if let s = String(data: lineData, encoding: .utf8) { lines.append(s) }
            }
            buf.lock.unlock()
            guard !lines.isEmpty else { return }
            Task { @MainActor in
                for l in lines { self?.handleLine(l) }
            }
        }
        p.terminationHandler = { [weak self] proc in
            handle.readabilityHandler = nil
            let status = proc.terminationStatus
            Task { @MainActor in
                guard let self else { return }
                self.updating = false
                self.progressText = ""
                self.updateProc = nil
                self.loadSources()   // 刷新 lastHits/failures/自动停用状态
                self.loadChannels()
                if self.channels.isEmpty && previousCount > 0,
                   let d = try? Data(contentsOf: self.backupChannelsURL),
                   let old = try? JSONDecoder().decode(LiveChannelsFile.self, from: d), !old.channels.isEmpty {
                    try? d.write(to: self.channelsURL, options: .atomic)
                    self.loadChannels()
                    self.resultNotice = L.t("这次更新没有拿到频道（网络或源站暂时失败），已保留原来的 \(self.channels.count) 个频道",
                                            "Update returned no channels (network/source failure) — kept the previous \(self.channels.count) channels")
                    Log.shared.info("live: update got 0 channels — restored \(self.channels.count) channels from backup")
                } else if self.channels.isEmpty {
                    self.resultNotice = L.t("这次更新没有拿到频道，请检查网络或订阅源", "Update returned no channels — check network or sources")
                    Log.shared.info("live: update got 0 channels — nothing to restore")
                } else if previousCount > 0 && self.channels.count * 2 < previousCount {
                    self.resultNotice = L.t("本次只验证到 \(self.channels.count) 个频道（上次 \(previousCount) 个），部分源站可能暂时不可用；旧列表已备份为 channels.json.bak",
                                            "Only \(self.channels.count) channels verified (previously \(previousCount)); some sources may be down — previous list saved as channels.json.bak")
                } else {
                    self.resultNotice = nil
                }
                if self.resultNotice == nil && status != 0 {
                    self.resultNotice = L.t("更新异常结束（退出码 \(status)），已保留原有频道",
                                            "Update ended abnormally (exit \(status)) — kept existing channels")
                }
                Log.shared.info("live: update finished status=\(status) channels=\(self.channels.count) previous=\(previousCount)")
                NotificationCenter.default.post(name: .liveChannelsUpdated, object: nil)
            }
        }
        do {
            try p.run()
        } catch {
            updating = false
            progressText = ""
            updateProc = nil
            Log.shared.error("live: failed to launch eaves-live: \(error.localizedDescription)")
        }
    }

    private func handleLine(_ line: String) {
        if line.hasPrefix("FETCH ") {
            // FETCH i/n name entries=.. added=.. channels=..
            let rest = String(line.dropFirst(6))
            progressText = L.t("拉取源 \(rest)", "Fetching \(rest)")
        } else if line.hasPrefix("VALIDATING ") {
            progressText = L.t("正在验证直播源…", "Verifying streams…")
        } else if line.hasPrefix("PROGRESS ") {
            let rest = String(line.dropFirst(9))   // "done/total ok=K"
            let parts = rest.split(separator: " ")
            if parts.count >= 2 {
                progressText = L.t("验证直播源 \(parts[0]) \(parts[1])", "Verifying \(parts[0]) \(parts[1])")
            } else {
                progressText = L.t("正在验证直播源…", "Verifying streams…")
            }
        } else if line.hasPrefix("FFPROBE ") {
            progressText = L.t("探测清晰度 \(String(line.dropFirst(8)))", "Probing quality \(String(line.dropFirst(8)))")
        } else if line.hasPrefix("PROGRESS_FFPROBE ") {
            progressText = L.t("探测清晰度 \(String(line.dropFirst(17)))", "Probing quality \(String(line.dropFirst(17)))")
        } else if line.hasPrefix("DONE ") {
            progressText = L.t("整理完成", "Finishing…")
        } else if line.hasPrefix("SOURCES ") {
            progressText = L.t("读取直播源…", "Loading sources…")
        } else if line.hasPrefix("WARN ") {
            Log.shared.info("live: \(line)")
        }
    }

    /// 插件被移除时调用：数据保留，界面状态清空。
    func pluginUninstalled() {
        if updating { updateProc?.terminate() }
        updating = false
        progressText = ""
        LiveWindowController.shared.close()
    }
}

extension Notification.Name {
    static let liveChannelsUpdated = Notification.Name("LiveChannelsUpdated")
}
