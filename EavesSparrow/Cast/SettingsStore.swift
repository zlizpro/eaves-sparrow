import Foundation

enum PlayerKind: String, Codable, CaseIterable, Sendable {
    case embedded   // 内嵌 MPV（libmpv + 自绘窗口 HUD）
    case mpv        // 外部 mpv 子进程
    case iina       // IINA（iina-cli + mpv IPC）
    case browser    // 系统默认浏览器

    var title: String {
        switch self {
        case .embedded: return L.t("内嵌 MPV (libmpv)", "Embedded MPV (libmpv)")
        case .mpv: return L.t("外部 mpv", "External mpv")
        case .iina: return "IINA"
        case .browser: return L.t("浏览器", "Browser")
        }
    }
}

struct AppSettings: Codable, Sendable {
    var friendlyName: String = "\((Locale.preferredLanguages.first ?? "en").hasPrefix("zh") ? "檐雀" : "Eaves Sparrow")(\(Host.current().localizedName ?? "Mac"))"
    var uuid: String = UUID().uuidString.lowercased()
    var port: UInt16 = 0          // 0 = system-assigned (auto)
    var defaultVolume: Int = 100
    var ontop: Bool = true
    var hwdecEnabled: Bool = true
    var player: String = PlayerKind.embedded.rawValue
    var webAutoCopy: Bool = true

    // --- added 2026-12-20 (settings page completion) ---
    var startAtLogin: Bool = false
    var autoStartCast: Bool = true              // begin receiving (start casting) right after launch
    var menuBarIconStyle: String = "template"   // template (monochrome glyph) | color (app icon)
    var language: String = "system"             // system | zh | en
    var appearance: String = "system"           // system | light | dark  (NSApp.appearance)
    var playerWindowSize: String = "standard"   // small | standard | large
    var playerWindowPosition: String = "center" // center | topRight | topLeft | bottomRight | bottomLeft
    var mpvPath: String = ""                    // empty = auto-detect
    var castEnabled: Bool = false               // M5: Google Cast via optional cast-receiver plugin
    var castPlusEnabled: Bool = false           // Cast+ (HarmonyOS wireless projection) plugin
    var castPlusProfile: String = "1080p60"      // Cast+ video profile
    var castPlusViewMode: String = "auto"        // auto | trim-sides | soft-sides | compact
    var castPlusMirrorControl: Bool = true       // UIBC reverse control default on (C toggles)
    var castReceiveEnabled: Bool = false        // 统一投屏开关：果多 / 云视听小电视（NVA + GuoDuo）
    var nvaEnabled: Bool = false                // M5: NVA 哔哩必连 (Bilibili TV) protocol
    var guoduoEnabled: Bool = false             // GuoDuo TV protocol (果多手机版「投到电视」/遥控)
    var liveEnabled: Bool = false            // Live TV plugin enabled (island dropdown + menu item)
    var liveAutoUpdate: Bool = true             // live plugin: auto-refresh/verify channels every 24h
    var liveAutoDiscover: Bool = true           // live plugin: auto-discover new public sources every 7 days
    var localSendEnabled: Bool = true           // LocalSend-compatible file receiving (port 53317)  [eavesparrow default on]
    // --- 2026-12-20 Macast 对齐 ---
    var autoCheckUpdate: Bool = false           // [eavesparrow] 检查的是幕投仓库发布，檐雀不自动查
    var forceDedicatedGPU: Bool = false         // mpv --macos-force-dedicated-gpu (dual-GPU Macs)
    var blockedInterfaces: [String] = []        // SSDP: never use these network interfaces
    var additionalInterfaces: [String] = []     // SSDP: also use these (e.g. utun)
    var photoInterval: Int = 4                  // seconds between cast photos in local slideshow

    enum CodingKeys: String, CodingKey {
        case castPlusEnabled, castPlusProfile, castPlusViewMode, castPlusMirrorControl
        case friendlyName, uuid, port, defaultVolume, ontop, hwdecEnabled, player, webAutoCopy
        case startAtLogin, autoStartCast, menuBarIconStyle, language, appearance, playerWindowSize, playerWindowPosition, mpvPath, castEnabled, castReceiveEnabled, nvaEnabled, guoduoEnabled, liveEnabled, liveAutoUpdate, liveAutoDiscover, localSendEnabled
        case autoCheckUpdate, forceDedicatedGPU, blockedInterfaces, additionalInterfaces, photoInterval
    }

    init() {}

    /// Tolerant decoding: files written by older builds (missing newer keys) still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        friendlyName = try c.decodeIfPresent(String.self, forKey: .friendlyName) ?? d.friendlyName
        uuid = try c.decodeIfPresent(String.self, forKey: .uuid) ?? d.uuid
        port = try c.decodeIfPresent(UInt16.self, forKey: .port) ?? 0
        defaultVolume = try c.decodeIfPresent(Int.self, forKey: .defaultVolume) ?? 100
        ontop = try c.decodeIfPresent(Bool.self, forKey: .ontop) ?? true
        hwdecEnabled = try c.decodeIfPresent(Bool.self, forKey: .hwdecEnabled) ?? true
        player = try c.decodeIfPresent(String.self, forKey: .player) ?? PlayerKind.embedded.rawValue
        webAutoCopy = try c.decodeIfPresent(Bool.self, forKey: .webAutoCopy) ?? true
        startAtLogin = try c.decodeIfPresent(Bool.self, forKey: .startAtLogin) ?? false
        autoStartCast = try c.decodeIfPresent(Bool.self, forKey: .autoStartCast) ?? true
        menuBarIconStyle = try c.decodeIfPresent(String.self, forKey: .menuBarIconStyle) ?? "template"
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "system"
        appearance = try c.decodeIfPresent(String.self, forKey: .appearance) ?? "system"
        playerWindowSize = try c.decodeIfPresent(String.self, forKey: .playerWindowSize) ?? "standard"
        playerWindowPosition = try c.decodeIfPresent(String.self, forKey: .playerWindowPosition) ?? "center"
        mpvPath = try c.decodeIfPresent(String.self, forKey: .mpvPath) ?? ""
        castEnabled = try c.decodeIfPresent(Bool.self, forKey: .castEnabled) ?? false
        castPlusEnabled = try c.decodeIfPresent(Bool.self, forKey: .castPlusEnabled) ?? false
        castPlusProfile = try c.decodeIfPresent(String.self, forKey: .castPlusProfile) ?? "1080p60"
        castPlusViewMode = try c.decodeIfPresent(String.self, forKey: .castPlusViewMode) ?? "auto"
        castPlusMirrorControl = try c.decodeIfPresent(Bool.self, forKey: .castPlusMirrorControl) ?? true
        nvaEnabled = try c.decodeIfPresent(Bool.self, forKey: .nvaEnabled) ?? false
        guoduoEnabled = try c.decodeIfPresent(Bool.self, forKey: .guoduoEnabled) ?? false
        castReceiveEnabled = try c.decodeIfPresent(Bool.self, forKey: .castReceiveEnabled) ?? (nvaEnabled || guoduoEnabled)
        liveEnabled = try c.decodeIfPresent(Bool.self, forKey: .liveEnabled) ?? false
        liveAutoUpdate = try c.decodeIfPresent(Bool.self, forKey: .liveAutoUpdate) ?? true
        liveAutoDiscover = try c.decodeIfPresent(Bool.self, forKey: .liveAutoDiscover) ?? true
        localSendEnabled = try c.decodeIfPresent(Bool.self, forKey: .localSendEnabled) ?? true
        autoCheckUpdate = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdate) ?? false
        forceDedicatedGPU = try c.decodeIfPresent(Bool.self, forKey: .forceDedicatedGPU) ?? false
        blockedInterfaces = try c.decodeIfPresent([String].self, forKey: .blockedInterfaces) ?? []
        additionalInterfaces = try c.decodeIfPresent([String].self, forKey: .additionalInterfaces) ?? []
        photoInterval = max(1, min(60, try c.decodeIfPresent(Int.self, forKey: .photoInterval) ?? 4))
    }
}

final class SettingsStore {
    static let shared = SettingsStore()

    let path: URL
    private(set) var settings: AppSettings

    private init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        path = dir.appendingPathComponent("settings.json")
        if let data = try? Data(contentsOf: path),
           let s = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = s
        } else {
            settings = AppSettings()
            save()
        }
        Log.shared.info("settings loaded from \(path.path)")
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(settings) {
            try? data.write(to: path, options: .atomic)
        }
    }

    func update(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        save()
    }

    /// Replace the whole settings struct (web admin JSON editor) and persist it.
    func replace(_ newSettings: AppSettings) {
        settings = newSettings
        save()
    }
}
