//
//  LvguoCore.swift
//  eavesparrow
//
//  GuoDuo TV 协议（果多）的取流核心 lvguo-core（GPL-3.0 · Amor5207/lvguo-core）。
//  dlopen 动态库 + C ABI：lvguo_init / lvguo_call / lvguo_free / lvguo_shutdown。
//  插件在 ~/Library/Application Support/EavesSparrow/Plugins/lvguo-core/<arch>.dylib
//  （PluginKind.lvguoCore：设置页插件行 / PluginInstaller 下载·安装·移除，sha256 校验）。
//

import Foundation

enum LvguoCoreStore {
    static let releaseTag = "core-v1.5.1"
    static let version = "1.5.1"

    static var archKey: String {
        #if arch(arm64)
        return "macos-aarch64"
        #else
        return "macos-x86_64"
        #endif
    }

    static var sha256: String {
        #if arch(arm64)
        return "9947b5e8a1f2e0168c6de739ea16c0bce0d22e017f423ce0173b5c31462664a7"
        #else
        return "1b513c06a4872cfd9aa37341992161417c72d208fd30c14d77d59aa78120326f"
        #endif
    }

    static var dylibName: String { "lvguo-core-\(archKey).dylib" }

    /// Installed by PluginInstaller as the optional plugin "lvguo-core"
    /// (~/Library/Application Support/EavesSparrow/Plugins/lvguo-core/).
    static var dirURL: URL {
        PluginStore.shared.dir(for: .lvguoCore)
    }

    static var dylibURL: URL {
        dirURL.appendingPathComponent(dylibName)
    }

    static var downloadURL: URL {
        URL(string: "https://github.com/Amor5207/lvguo-core/releases/download/\(releaseTag)/lvguo-core-\(archKey).dylib")!
    }

    static func isInstalled() -> Bool {
        FileManager.default.fileExists(atPath: dylibURL.path)
    }
}

/// dlopen wrapper around lvguo-core's C ABI. Thread-safe (serializes calls with a lock).
final class LvguoCore: @unchecked Sendable {
    private var handle: UnsafeMutableRawPointer?
    private var pVersion: (@convention(c) () -> UnsafePointer<CChar>)?
    private var pAbi: (@convention(c) () -> UInt32)?
    private var pInit: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?)?
    private var pCall: (@convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?)?
    private var pFree: (@convention(c) (UnsafeMutableRawPointer?) -> Void)?
    private var pShutdown: (@convention(c) () -> Void)?
    private let lock = NSLock()
    private(set) var ready = false
    private(set) var version = ""
    private(set) var mediaBase = ""
    private(set) var lastError = ""

    static var dataDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/GuoDuo", isDirectory: true)
    }

    private func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        guard let h = handle, let p = dlsym(h, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    /// Load the dylib and initialise the core (once). Returns true on success.
    @discardableResult
    func start() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if ready { return true }
        let path = LvguoCoreStore.dylibURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            lastError = "lvguo-core not installed"
            return false
        }
        guard let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            lastError = String(cString: dlerror())
            Log.shared.error("GuoDuo core dlopen failed: \(lastError)")
            return false
        }
        handle = h
        pVersion = symbol("lvguo_core_version", (@convention(c) () -> UnsafePointer<CChar>).self)
        pAbi = symbol("lvguo_core_abi_version", (@convention(c) () -> UInt32).self)
        pInit = symbol("lvguo_init", (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?).self)
        pCall = symbol("lvguo_call", (@convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?).self)
        pFree = symbol("lvguo_free", (@convention(c) (UnsafeMutableRawPointer?) -> Void).self)
        pShutdown = symbol("lvguo_shutdown", (@convention(c) () -> Void).self)
        guard pVersion != nil, pInit != nil, pCall != nil, pFree != nil else {
            lastError = "lvguo-core symbols missing"
            Log.shared.error("GuoDuo core: \(lastError)")
            return false
        }
        version = pVersion.map { String(cString: $0()) } ?? ""
        let dir = Self.dataDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // fastDns: the local DNS resolver can return 0.0.0.0 for ByteDance log/applog hosts
        // (adblock / fake-ip); the core's own fast DNS resolves them properly.
        let cfg: [String: Any] = [
            "dataDir": dir.path,
            "hostKind": "custom",
            "options": ["fastDns": "on"],
        ]
        let cfgStr = (try? JSONSerialization.data(withJSONObject: cfg)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let r = cfgStr.withCString { pInit?($0) }
        let obj = take(r)
        if (obj["ok"] as? Bool) == true, let data = obj["data"] as? [String: Any] {
            mediaBase = data["mediaBaseUrl"] as? String ?? ""
            ready = true
            Log.shared.info("GuoDuo core ready version=\(version) media=\(mediaBase)")
            return true
        }
        lastError = (obj["error"] as? String) ?? "init failed"
        Log.shared.error("GuoDuo core init failed: \(lastError)")
        return false
    }

    func shutdown() {
        lock.lock()
        defer { lock.unlock() }
        if ready { pShutdown?() }
        if let h = handle { dlclose(h) }
        handle = nil
        ready = false
        mediaBase = ""
    }

    /// Call a core action; returns the decoded `{ok, data|error}` object.
    func call(_ action: String, _ params: [String: Any] = [:]) -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        guard ready, let pCall else { return ["ok": false, "error": lastError.isEmpty ? "core not ready" : lastError] }
        let paramsData = (try? JSONSerialization.data(withJSONObject: params)) ?? Data("{}".utf8)
        let paramsStr = String(decoding: paramsData, as: UTF8.self)
        let raw = action.withCString { a in paramsStr.withCString { p in pCall(a, p) } }
        return take(raw)
    }

    private func take(_ ptr: UnsafeMutableRawPointer?) -> [String: Any] {
        guard let ptr else { return ["ok": false, "error": "core returned null"] }
        let s = String(cString: ptr.assumingMemoryBound(to: CChar.self))
        pFree?(ptr)
        guard let d = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            return ["ok": false, "error": "bad core response"]
        }
        return obj
    }
}
