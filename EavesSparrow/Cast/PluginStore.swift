//
//  PluginStore.swift
//  eavesparrow
//
//  可选二进制插件（libmpv 内嵌播放器 / cast-receiver Google Cast 接收器）：
//  plugins.json 目录（GitHub Pages）→ 下载 → sha256 校验 → 解压到
//  ~/Library/Application Support/EavesSparrow/Plugins/<id>/ → 自动启用。
//

import Foundation
import CryptoKit
import Combine

enum PluginKind: String, CaseIterable {
    case libmpv = "libmpv"
    case castReceiver = "cast-receiver"
    case lvguoCore = "lvguo-core"
    case live = "live"

    var title: String {
        switch self {
        case .libmpv: return L.t("内嵌播放器 (libmpv)", "Embedded player (libmpv)")
        case .castReceiver: return L.t("Google Cast 接收器", "Google Cast receiver")
        case .lvguoCore: return L.t("果多取流核心 (lvguo-core)", "GuoDuo core (lvguo-core)")
        case .live: return L.t("电视直播 (live)", "Live TV")
        }
    }
    var dirName: String { rawValue }
}

struct PluginManifest: Codable {
    let id: String
    let version: String
    let minAppVersion: String?
    let name: String?
}

struct PluginCatalogEntry: Codable {
    let version: String
    let minAppVersion: String
    let url: String
    let sha256: String
    let size: Int?
}

enum PluginInstallError: Error, LocalizedError {
    case catalogUnavailable
    case noEntry
    case badURL
    case httpError(Int)
    case shaMismatch
    case unzipFailed
    case badManifest
    case tooOldApp(need: String)
    case unsafeArchive

    var errorDescription: String? {
        switch self {
        case .catalogUnavailable: return L.t("无法获取插件列表（网络错误）", "Cannot fetch plugin catalog (network error)")
        case .noEntry: return L.t("插件列表里没有这个插件", "Plugin not found in catalog")
        case .badURL: return L.t("插件地址无效", "Invalid plugin URL")
        case .httpError(let c): return L.t("下载失败（HTTP \(c)）", "Download failed (HTTP \(c))")
        case .shaMismatch: return L.t("文件校验失败", "Checksum mismatch")
        case .unzipFailed: return L.t("解压失败", "Unzip failed")
        case .badManifest: return L.t("插件清单无效", "Invalid plugin manifest")
        case .tooOldApp(let need): return L.t("需要檐雀 v\(need) 或更新版本", "Requires Eaves Sparrow v\(need) or newer")
        case .unsafeArchive: return L.t("插件压缩包内容不安全", "Unsafe plugin archive")
        }
    }
}

final class PluginStore {
    static let shared = PluginStore()
    /// 插件目录：默认 GitHub Pages；本地测试可用环境变量 EAVES_PLUGIN_CATALOG_URL
    /// 或 Plugins/catalog-override.txt（一行 URL）临时指向本地服务器。
    static var catalogURL: URL {
        if let s = ProcessInfo.processInfo.environment["EAVES_PLUGIN_CATALOG_URL"], let u = URL(string: s) {
            return u
        }
        let override = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Plugins/catalog-override.txt")
        if let s = try? String(contentsOf: override, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !s.isEmpty, let u = URL(string: s) {
            return u
        }
        return URL(string: "https://zlizpro.github.io/eaves-sparrow/plugins.json")!
    }

    private let fm = FileManager.default

    var rootDir: URL {
        fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Plugins", isDirectory: true)
    }
    func dir(for kind: PluginKind) -> URL {
        rootDir.appendingPathComponent(kind.dirName, isDirectory: true)
    }
    func manifestURL(for kind: PluginKind) -> URL {
        dir(for: kind).appendingPathComponent("manifest.json")
    }
    var libmpvDylibURL: URL { dir(for: .libmpv).appendingPathComponent("libmpv.2.dylib") }
    var castReceiverBinaryURL: URL { dir(for: .castReceiver).appendingPathComponent("cast-receiver") }
    var lvguoCoreDylibURL: URL { dir(for: .lvguoCore).appendingPathComponent(LvguoCoreStore.dylibName) }
    var liveBinaryURL: URL { dir(for: .live).appendingPathComponent("eaves-live") }

    func installedVersion(_ kind: PluginKind) -> String? {
        let m = manifestURL(for: kind)
        guard let d = try? Data(contentsOf: m),
              let man = try? JSONDecoder().decode(PluginManifest.self, from: d) else { return nil }
        return man.version
    }

    func isInstalled(_ kind: PluginKind) -> Bool {
        switch kind {
        case .libmpv: return fm.fileExists(atPath: libmpvDylibURL.path)
        case .castReceiver: return fm.isExecutableFile(atPath: castReceiverBinaryURL.path)
        case .lvguoCore: return fm.fileExists(atPath: lvguoCoreDylibURL.path)
        case .live: return fm.isExecutableFile(atPath: liveBinaryURL.path) && fm.fileExists(atPath: dir(for: .live).appendingPathComponent("manifest.json").path)
        }
    }

    func remove(_ kind: PluginKind) {
        let d = dir(for: kind)
        if fm.fileExists(atPath: d.path) { try? fm.removeItem(at: d) }
    }
}

/// "0.2.8" >= "0.2.8" style numeric comparison.
func pluginVersionAtLeast(_ a: String, _ b: String) -> Bool {
    let x = a.split(separator: ".").map { Int($0) ?? 0 }
    let y = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(x.count, y.count) {
        let l = i < x.count ? x[i] : 0
        let r = i < y.count ? y[i] : 0
        if l != r { return l > r }
    }
    return true
}

@MainActor
final class PluginInstaller: ObservableObject {
    static let shared = PluginInstaller()

    enum State: Equatable {
        case idle
        case downloading(Double)   // 0...1（0 = 进度未知）
        case installing
        case failed(String)
    }

    @Published private(set) var states: [PluginKind: State] = [:]
    /// kind → installed version
    @Published private(set) var installed: [PluginKind: String] = [:]
    /// kind → 可用新版本（plugins.json 里的 version）
    @Published private(set) var outdated: [PluginKind: String] = [:]

    private let fm = FileManager.default
    private var busy: Set<PluginKind> = []

    init() {
        refresh()
    }

    var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
    }

    func refresh() {
        for k in PluginKind.allCases {
            installed[k] = PluginStore.shared.isInstalled(k) ? (PluginStore.shared.installedVersion(k) ?? "?") : nil
        }
    }

    func state(_ kind: PluginKind) -> State { states[kind] ?? .idle }

    func clearFailure(_ kind: PluginKind) {
        if case .failed = state(kind) { states[kind] = .idle }
    }

    private func catalog() async throws -> [String: PluginCatalogEntry] {
        var req = URLRequest(url: PluginStore.catalogURL)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw PluginInstallError.catalogUnavailable
            }
            return try JSONDecoder().decode([String: PluginCatalogEntry].self, from: data)
        } catch is PluginInstallError {
            throw PluginInstallError.catalogUnavailable
        } catch {
            throw PluginInstallError.catalogUnavailable
        }
    }

    /// 检查已安装插件是否有新版（对比 plugins.json 的 version）
    func checkForUpdates() async {
        guard let cat = try? await catalog() else { return }
        var new: [PluginKind: String] = [:]
        for k in PluginKind.allCases {
            guard let cur = installed[k], let entry = cat[k.rawValue] else { continue }
            if !pluginVersionAtLeast(cur, entry.version) { new[k] = entry.version }
        }
        outdated = new
    }

    /// 带进度的下载（URLSessionDownloadDelegate → 0...1 回调）
    private func downloadFile(from url: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws -> (URL, URLResponse) {
        let delegate = PluginDownloadDelegate()
        delegate.onProgress = onProgress
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(URL, URLResponse), Error>) in
            var resumed = false
            delegate.onFinish = { tmp, resp, err in
                guard !resumed else { return }
                resumed = true
                if let err = err { cont.resume(throwing: err); return }
                if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    cont.resume(throwing: PluginInstallError.httpError(http.statusCode)); return
                }
                guard let tmp = tmp, let resp = resp else {
                    cont.resume(throwing: PluginInstallError.badURL); return
                }
                cont.resume(returning: (tmp, resp))
            }
            let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
            delegate.session = session
            session.downloadTask(with: URLRequest(url: url)).resume()
        }
    }

    /// 列出 zip 条目（用于拒绝绝对路径 / `..` 穿越）
    private static func zipEntries(_ zip: String) async -> [String]? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                p.arguments = ["-Z1", zip]
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                do { try p.run(); p.waitUntilExit() } catch { cont.resume(returning: nil); return }
                let d = pipe.fileHandleForReading.readDataToEndOfFile()
                let out = String(data: d, encoding: .utf8) ?? ""
                cont.resume(returning: out.split(whereSeparator: { $0.isNewline }).map(String.init))
            }
        }
    }

    /// 一键安装：下载（带进度）→ 校验 → 解压 → 校验 manifest/minAppVersion → 落盘到 Plugins/<id>/
    /// 果多取流核心（lvguo-core）在插件目录里还没有条目时，回退到直接下载官方 macOS dylib（sha256 固定在校验表里）。
    func install(_ kind: PluginKind) async {
        guard !busy.contains(kind) else { return }
        busy.insert(kind)
        defer { busy.remove(kind) }
        states[kind] = .downloading(0)
        do {
            do {
                let cat = try await catalog()
                guard let entry = cat[kind.rawValue] else { throw PluginInstallError.noEntry }
                try await installZip(kind, entry)
            } catch {
                guard kind == .lvguoCore else { throw error }
                Log.shared.info("plugin install (\(kind.rawValue)): catalog unavailable → direct download (\(error.localizedDescription))")
                try await installLvguoDirect()
            }
            refresh()
            states[kind] = .idle
            outdated[kind] = nil
            Log.shared.info("plugin installed: \(kind.rawValue) v\(installed[kind] ?? "?") → \(PluginStore.shared.dir(for: kind).path)")
            if kind == .lvguoCore {
                if AppModel.shared.settings.guoduoEnabled {
                    AppModel.shared.castPluginDidChange()
                } else {
                    AppModel.shared.setGuoduo(true)
                }
            }
            if kind == .libmpv {
                // 预热：首次 dlopen 50+ 个 dylib 可能要十几秒（系统校验），放后台先加载掉
                DispatchQueue.global(qos: .utility).async { _ = MPVLoader.shared.load() }
            }
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            states[kind] = .failed(msg)
            Log.shared.error("plugin install failed (\(kind.rawValue)): \(msg)")
        }
    }

    /// 确保 live 插件存在且支持 discover：缺失→自动安装；版本 < 1.1.0 → 自动更新到目录最新版。
    /// 返回 true 表示可以启动 discover。
    func ensureLivePluginReady() async -> Bool {
        let store = PluginStore.shared
        if !store.isInstalled(.live) {
            await install(.live)
            return store.isInstalled(.live)
        }
        let cur = store.installedVersion(.live) ?? "0"
        let minRequired = "1.1.0"
        do {
            let cat = try await catalog()
            if let entry = cat["live"], !pluginVersionAtLeast(cur, entry.version) {
                Log.shared.info("live plugin outdated v\(cur) → updating to v\(entry.version)")
                await install(.live)
                let now = store.installedVersion(.live) ?? "0"
                Log.shared.info("live plugin updated: v\(cur) → v\(now) (catalog v\(entry.version))")
                return pluginVersionAtLeast(now, minRequired)
            }
        } catch {
            Log.shared.info("live plugin update check failed (using v\(cur)): \(error.localizedDescription)")
        }
        return pluginVersionAtLeast(cur, minRequired)
    }

    /// Zip-based install from the plugin catalog (libmpv / cast-receiver / future catalog entries).
    private func installZip(_ kind: PluginKind, _ entry: PluginCatalogEntry) async throws {
        guard let url = URL(string: entry.url), url.scheme?.hasPrefix("http") == true else {
            throw PluginInstallError.badURL
        }
        if !entry.minAppVersion.isEmpty, !pluginVersionAtLeast(appVersion, entry.minAppVersion) {
            throw PluginInstallError.tooOldApp(need: entry.minAppVersion)
        }
        let (tmp, resp) = try await downloadFile(from: url) { [weak self] p in
            Task { @MainActor in self?.states[kind] = .downloading(p) }
        }
        defer { try? fm.removeItem(at: tmp) }
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw PluginInstallError.httpError(http.statusCode)
        }
        let data = try Data(contentsOf: tmp)
        if !entry.sha256.isEmpty {
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard hash.lowercased() == entry.sha256.lowercased() else {
                throw PluginInstallError.shaMismatch
            }
        }
        states[kind] = .installing
        let work = fm.temporaryDirectory.appendingPathComponent("eaves-plugin-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let zipURL = work.appendingPathComponent("plugin.zip")
        try data.write(to: zipURL)
        guard let entries = await Self.zipEntries(zipURL.path), !entries.isEmpty else {
            throw PluginInstallError.unzipFailed
        }
        for e in entries {
            if e.hasPrefix("/") || e.split(separator: "/").contains("..") {
                throw PluginInstallError.unsafeArchive
            }
        }
        let extract = work.appendingPathComponent("x", isDirectory: true)
        try fm.createDirectory(at: extract, withIntermediateDirectories: true)
        let ok = await Self.runProcess("/usr/bin/ditto", ["-x", "-k", zipURL.path, extract.path])
        guard ok else { throw PluginInstallError.unzipFailed }

        let manURL = extract.appendingPathComponent("manifest.json")
        guard let md = try? Data(contentsOf: manURL),
              let man = try? JSONDecoder().decode(PluginManifest.self, from: md),
              man.id == kind.rawValue else { throw PluginInstallError.badManifest }
        if let reqV = man.minAppVersion, !reqV.isEmpty, !pluginVersionAtLeast(appVersion, reqV) {
            throw PluginInstallError.tooOldApp(need: reqV)
        }

        let dest = PluginStore.shared.dir(for: kind)
        try? fm.removeItem(at: dest)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: extract, to: dest)
        if kind == .castReceiver {
            let bin = PluginStore.shared.castReceiverBinaryURL.path
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin)
        } else if kind == .live {
            let bin = PluginStore.shared.liveBinaryURL.path
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin)
        }
    }

    /// Fallback for the GuoDuo core: no plugin-catalog entry (yet) → pull the official macOS
    /// dylib (lvguo-core v1.5.1, GPL-3.0) straight from its GitHub release and write our manifest.
    private func installLvguoDirect() async throws {
        let kind = PluginKind.lvguoCore
        let (tmp, resp) = try await downloadFile(from: LvguoCoreStore.downloadURL) { [weak self] p in
            Task { @MainActor in self?.states[kind] = .downloading(p) }
        }
        defer { try? fm.removeItem(at: tmp) }
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw PluginInstallError.httpError(http.statusCode)
        }
        let data = try Data(contentsOf: tmp)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash.lowercased() == LvguoCoreStore.sha256.lowercased() else {
            throw PluginInstallError.shaMismatch
        }
        states[kind] = .installing
        let dest = PluginStore.shared.dir(for: kind)
        try? fm.removeItem(at: dest)
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        try data.write(to: LvguoCoreStore.dylibURL)
        let man = PluginManifest(id: kind.rawValue, version: LvguoCoreStore.version,
                                 minAppVersion: nil, name: "GuoDuo core (lvguo-core)")
        try JSONEncoder().encode(man).write(to: dest.appendingPathComponent("manifest.json"))
    }

    func uninstall(_ kind: PluginKind) {
        PluginStore.shared.remove(kind)
        switch kind {
        case .libmpv:
            // 正在用内嵌播放器 → 自动切到可用的外部播放器
            if AppModel.shared.playerKind == .embedded {
                if MPVProcessEngine.resolveMPVPath() != nil {
                    AppModel.shared.setPlayer(.mpv)
                } else if MPVProcessEngine.resolveIINAPath() != nil {
                    AppModel.shared.setPlayer(.iina)
                } else {
                    AppModel.shared.setPlayer(.browser)
                }
            }
        case .castReceiver:
            if AppModel.shared.settings.castEnabled { AppModel.shared.setCast(false) }
        case .lvguoCore:
            if AppModel.shared.settings.castReceiveEnabled {
                AppModel.shared.castPluginDidChange()
            } else if AppModel.shared.settings.guoduoEnabled {
                AppModel.shared.setGuoduo(false)
            }
        case .live:
            LiveService.shared.pluginUninstalled()
            if AppModel.shared.settings.liveEnabled { AppModel.shared.setLive(false) }
        }
        refresh()
        states[kind] = .idle
        outdated[kind] = nil
        Log.shared.info("plugin uninstalled: \(kind.rawValue)")
    }

    private static func runProcess(_ launchPath: String, _ args: [String]) async -> Bool {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: launchPath)
                p.arguments = args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do {
                    try p.run()
                    p.waitUntilExit()
                    cont.resume(returning: p.terminationStatus == 0)
                } catch {
                    cont.resume(returning: false)
                }
            }
        }
    }
}

/// URLSessionDownloadDelegate 包装：进度 + 完成回调（把临时文件搬到自己的路径，避免回调后失效）
private final class PluginDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    var onProgress: (@Sendable (Double) -> Void)?
    var onFinish: ((URL?, URLResponse?, Error?) -> Void)?
    var session: URLSession?
    private var finished = false

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let p = min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress?(p)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("eaves-plugindl-\(UUID().uuidString).zip")
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            finish(dest, downloadTask.response, nil)
        } catch {
            finish(nil, downloadTask.response, error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            finish(nil, task.response, error)
        } else if !finished {
            finish(nil, task.response, NSError(domain: "PluginDownload", code: -1,
                                              userInfo: [NSLocalizedDescriptionKey: "download incomplete"]))
        }
    }

    private func finish(_ url: URL?, _ response: URLResponse?, _ error: Error?) {
        if finished { return }
        finished = true
        session?.finishTasksAndInvalidate()
        session = nil
        DispatchQueue.main.async { self.onFinish?(url, response, error) }
    }
}
