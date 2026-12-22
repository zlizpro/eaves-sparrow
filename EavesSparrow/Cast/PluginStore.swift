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

    var title: String {
        switch self {
        case .libmpv: return L.t("内嵌播放器 (libmpv)", "Embedded player (libmpv)")
        case .castReceiver: return L.t("Google Cast 接收器", "Google Cast receiver")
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
        }
    }
}

final class PluginStore {
    static let shared = PluginStore()
    static let catalogURL = URL(string: "https://zlizpro.github.io/eaves-sparrow/plugins.json")!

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
        case downloading
        case installing
        case failed(String)
    }

    @Published private(set) var states: [PluginKind: State] = [:]
    /// kind → installed version
    @Published private(set) var installed: [PluginKind: String] = [:]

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

    /// 一键安装：下载 → 校验 → 解压 → 校验 manifest/minAppVersion → 落盘到 Plugins/<id>/
    func install(_ kind: PluginKind) async {
        guard !busy.contains(kind) else { return }
        busy.insert(kind)
        defer { busy.remove(kind) }
        states[kind] = .downloading
        do {
            let cat = try await catalog()
            guard let entry = cat[kind.rawValue] else { throw PluginInstallError.noEntry }
            guard let url = URL(string: entry.url), url.scheme?.hasPrefix("http") == true else {
                throw PluginInstallError.badURL
            }
            if !entry.minAppVersion.isEmpty, !pluginVersionAtLeast(appVersion, entry.minAppVersion) {
                throw PluginInstallError.tooOldApp(need: entry.minAppVersion)
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 120
            let (tmp, resp) = try await URLSession.shared.download(for: req)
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
            }
            refresh()
            states[kind] = .idle
            Log.shared.info("plugin installed: \(kind.rawValue) v\(man.version) → \(dest.path)")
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
        }
        refresh()
        states[kind] = .idle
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
