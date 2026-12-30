//
//  EavesSparrowApp.swift
//  EavesSparrowApp
//
//  Created by Harsh Vardhan  Goswami  on 02/08/24.
//

import AVFoundation
import Combine
import Defaults
import KeyboardShortcuts
import LyricsCore
import Sparkle
import SwiftUI
import UserNotifications

@main
struct DynamicNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Default(.menubarIcon) var showMenuBarIcon
    @Default(.lyricsDesktopEnabled) var desktopLyricsEnabled
    @Default(.lyricsAutoSaveToLocalFolder) var lyricsAutoSaveToLocalFolder
    @Default(.lyricsAutoSaveBesideTrack) var lyricsAutoSaveBesideTrack
    @Default(.lyricsAutoEmbedTag) var lyricsAutoEmbedTag
    @Default(.lyricsMenuBarEnabled) var lyricsMenuBarEnabled
    @Default(.lyricsDesktopClickThrough) var lyricsDesktopClickThrough
    @Environment(\.openWindow) var openWindow

    let updaterController: SPUStandardUpdaterController

    init() {
        configureMacPluginKit()
        // CLI 无头模式（融合幕投的 --cli）
        let cliArgs = CommandLine.arguments
        if cliArgs.contains("--cli") || cliArgs.contains("--headless") {
            CLIRunner.run()
        }
        if cliArgs.contains("--version") || cliArgs.contains("-v") {
            let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
            print("檐雀 \(v)")
            exit(0)
        }
        // 去沙盒一次性迁移（先于任何 Defaults 读取）
        SandboxMigration.migrateIfNeeded()
        // 品牌/技术名迁移（Yanque → EavesSparrow）：数据目录/偏好/登录项
        BrandMigration.runIfNeeded()
        // 语言选择：在读取任何本地化字符串前先把 AppleLanguages 落好
        LanguageManager.applyStoredLanguage()

        updaterController = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

        // Initialize the settings window controller with the updater controller
        SettingsWindowController.shared.setUpdaterController(updaterController)
    }

    var body: some Scene {
        MenuBarExtra(isInserted: $showMenuBarIcon) {
            Button("Settings") {
                DispatchQueue.main.async {
                    SettingsWindowController.shared.showWindow()
                }
            }
            .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
            CheckForUpdatesView(updater: updaterController.updater)
            Toggle("Desktop lyrics", isOn: $desktopLyricsEnabled)
            Menu("歌词") {
                Button("搜索歌词…") { LyricsSearchWindowController.shared.show() }
                Divider()
                Toggle("Auto-save lyrics to local folder", isOn: $lyricsAutoSaveToLocalFolder)
                Toggle("Auto-save .lrc beside track", isOn: $lyricsAutoSaveBesideTrack)
                Toggle("Auto-write lyrics to audio tag", isOn: $lyricsAutoEmbedTag)
                Divider()
                Button("保存歌词为 .lrc…") { Task { @MainActor in LyricsExporter.actionSaveAs() } }
                Button("保存到本地歌词文件夹") { Task { @MainActor in LyricsExporter.actionSaveToLocalFolder() } }
                Button("写入音乐文件（当前曲目）") { Task { @MainActor in LyricsExporter.actionEmbedIntoMusicFile() } }
                Divider()
                Button("歌词列表…") { LyricsListWindowController.shared.show() }
                Button("歌词偏移 +100 ms") { LyricsDisplay.adjustOffset(by: 100) }
                Button("歌词偏移 −100 ms") { LyricsDisplay.adjustOffset(by: -100) }
                Button("重置歌词偏移") { Defaults[.lyricsOffsetMs] = 0 }
                Button("标记为错误的歌词") { LyricsManager.shared.markCurrentWrong() }
                Divider()
                Toggle("菜单栏歌词", isOn: $lyricsMenuBarEnabled)
                Toggle("锁定桌面歌词（点击穿透）", isOn: $lyricsDesktopClickThrough)
            }
            Button(L.t("发送消息…", "Send Message…")) { MessageWindowController.shared.show() }
            if PluginStore.shared.isInstalled(.live) && AppModel.shared.settings.liveEnabled {
                Button(L.t("电视直播管理…", "Live TV Manager…")) { LiveWindowController.shared.show() }
            }
            Toggle("Cast receiver", isOn: Binding(
                get: { AppModel.shared.isRunning },
                set: { on in if on { AppModel.shared.start() } else { AppModel.shared.stop() } }))
            Divider()
            Button("重启檐雀") {
                ApplicationRelauncher.restart()
            }
            Button("Quit", role: .destructive) {
                NSApplication.shared.terminate(self)
            }
            .keyboardShortcut(KeyEquivalent("Q"), modifiers: .command)
        } label: {
            MenuBarIconLabel()
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?
    var statusItem: NSStatusItem?
    var windows: [String: NSWindow] = [:] // UUID -> NSWindow
    var viewModels: [String: EavesSparrowViewModel] = [:] // UUID -> EavesSparrowViewModel
    var window: NSWindow?
    let vm: EavesSparrowViewModel = .init()
    @ObservedObject var coordinator = EavesSparrowViewCoordinator.shared
    var quickShareService = QuickShareService.shared
    var whatsNewWindow: NSWindow?
    var closeNotchTask: Task<Void, Never>?
    private var previousScreens: [NSScreen]?
    private var onboardingWindowController: NSWindowController?
    private var screenLockedObserver: Any?
    private var screenUnlockedObserver: Any?
    /// block 式 NotificationCenter 观察者 token（terminate 时统一移除）
    private var notifTokens: [NSObjectProtocol] = []
    private var isScreenLocked: Bool = false
    private var windowScreenDidChangeObserver: Any?
    private var dragDetectors: [String: DragDetector] = [:] // UUID -> DragDetector

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    /// 歌词全局快捷键（名称见 ShortcutConstants；默认未绑，用户在 设置 → 快捷方式 里设）
    @MainActor
    private func registerLyricsShortcuts() {
        KeyboardShortcuts.onKeyUp(for: .lyricsToggleDesktop) {
            Task { @MainActor in Defaults[.lyricsDesktopEnabled].toggle() }
        }
        KeyboardShortcuts.onKeyUp(for: .lyricsOffsetIncrease) {
            Task { @MainActor in LyricsDisplay.adjustOffset(by: 100) }
        }
        KeyboardShortcuts.onKeyUp(for: .lyricsOffsetDecrease) {
            Task { @MainActor in LyricsDisplay.adjustOffset(by: -100) }
        }
        KeyboardShortcuts.onKeyUp(for: .lyricsSearch) {
            Task { @MainActor in LyricsSearchWindowController.shared.show() }
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 再次确保语言覆盖在窗口/菜单创建前生效（App.init 里也已调用）
        LanguageManager.applyStoredLanguage()
        BrandMigration.runIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        for t in notifTokens { NotificationCenter.default.removeObserver(t) }
        notifTokens.removeAll()
        if let observer = screenLockedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            screenLockedObserver = nil
        }
        if let observer = screenUnlockedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            screenUnlockedObserver = nil
        }
        MusicManager.shared.destroy()
        cleanupDragDetectors()
        cleanupWindows()
        MainActor.assumeIsolated { AppModel.shared.stopSync() }
        XPCHelperClient.shared.stopMonitoringAccessibilityAuthorization()
    }

    @MainActor
    func onScreenLocked(_ notification: Notification) {
        isScreenLocked = true
        if !Defaults[.showOnLockScreen] {
            cleanupWindows()
        } else {
            enableSkyLightOnAllWindows()
        }
    }

    @MainActor
    func onScreenUnlocked(_ notification: Notification) {
        isScreenLocked = false
        if !Defaults[.showOnLockScreen] {
            adjustWindowPosition(changeAlpha: true)
        } else {
            disableSkyLightOnAllWindows()
        }
    }
    
    @MainActor
    private func enableSkyLightOnAllWindows() {
        if Defaults[.showOnAllDisplays] {
            windows.values.forEach { window in
                if let skyWindow = window as? EavesSparrowSkyLightWindow {
                    skyWindow.enableSkyLight()
                }
            }
        } else {
            if let skyWindow = window as? EavesSparrowSkyLightWindow {
                skyWindow.enableSkyLight()
            }
        }
    }
    
    @MainActor
    private func disableSkyLightOnAllWindows() {
        // Delay disabling SkyLight to avoid flicker during unlock transition
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            await MainActor.run {
                if Defaults[.showOnAllDisplays] {
                    self.windows.values.forEach { window in
                        if let skyWindow = window as? EavesSparrowSkyLightWindow {
                            skyWindow.disableSkyLight()
                        }
                    }
                } else {
                    if let skyWindow = self.window as? EavesSparrowSkyLightWindow {
                        skyWindow.disableSkyLight()
                    }
                }
            }
        }
    }

    private func cleanupWindows(shouldInvert: Bool = false) {
        let shouldCleanupMulti = shouldInvert ? !Defaults[.showOnAllDisplays] : Defaults[.showOnAllDisplays]
        
        if shouldCleanupMulti {
            windows.values.forEach { window in
                window.close()
                NotchSpaceManager.shared.notchSpace.windows.remove(window)
            }
            windows.removeAll()
            viewModels.removeAll()
        } else if let window = window {
            window.close()
            NotchSpaceManager.shared.notchSpace.windows.remove(window)
            if let obs = windowScreenDidChangeObserver {
                NotificationCenter.default.removeObserver(obs)
                windowScreenDidChangeObserver = nil
            }
            self.window = nil
        }
    }

    private func cleanupDragDetectors() {
        dragDetectors.values.forEach { detector in
            detector.stopMonitoring()
        }
        dragDetectors.removeAll()
    }

    private func setupDragDetectors() {
        cleanupDragDetectors()

        guard Defaults[.expandedDragDetection] else { return }

        if Defaults[.showOnAllDisplays] {
            for screen in NSScreen.screens {
                setupDragDetectorForScreen(screen)
            }
        } else {
            let preferredScreen: NSScreen? = window?.screen
                ?? NSScreen.screen(withUUID: coordinator.selectedScreenUUID)
                ?? NSScreen.main

            if let screen = preferredScreen {
                setupDragDetectorForScreen(screen)
            }
        }
    }

    private func setupDragDetectorForScreen(_ screen: NSScreen) {
        guard let uuid = screen.displayUUID else { return }
        
        let screenFrame = screen.frame
        let notchHeight = openNotchSize.height
        let notchWidth = openNotchSize.width
        
        // Create notch region at the top-center of the screen where an open notch would occupy
        let notchRegion = CGRect(
            x: screenFrame.midX - notchWidth / 2,
            y: screenFrame.maxY - notchHeight,
            width: notchWidth,
            height: notchHeight
        )
        
        let detector = DragDetector(notchRegion: notchRegion)
        
        detector.onDragEntersNotchRegion = { [weak self] in
            Task { @MainActor in
                self?.handleDragEntersNotchRegion(onScreen: screen)
            }
        }
        
        dragDetectors[uuid] = detector
        detector.startMonitoring()
    }

    private func handleDragEntersNotchRegion(onScreen screen: NSScreen) {
        guard let uuid = screen.displayUUID else { return }
        
        if Defaults[.showOnAllDisplays], let viewModel = viewModels[uuid] {
            viewModel.open()
            coordinator.currentView = .shelf
        } else if !Defaults[.showOnAllDisplays], let windowScreen = window?.screen, screen == windowScreen {
            vm.open()
            coordinator.currentView = .shelf
        }
    }

    private func createEavesSparrowWindow(for screen: NSScreen, with viewModel: EavesSparrowViewModel) -> NSWindow {
        let rect = NSRect(x: 0, y: 0, width: windowSize.width, height: windowSize.height)
        let styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel, .utilityWindow, .hudWindow]
        
        let window = EavesSparrowSkyLightWindow(contentRect: rect, styleMask: styleMask, backing: .buffered, defer: false)
        
        // Enable SkyLight only when screen is locked
        if isScreenLocked {
            window.enableSkyLight()
        } else {
            window.disableSkyLight()
        }

        window.contentView = NSHostingView(
            rootView: ContentView()
                .environmentObject(viewModel)
        )

        window.orderFrontRegardless()
        NotchSpaceManager.shared.notchSpace.windows.insert(window)

        // Observe when the window's screen changes so we can update drag detectors
        windowScreenDidChangeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeScreenNotification,
            object: window,
            queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.setupDragDetectors()
                }
        }
        return window
    }

    @MainActor
    private func positionWindow(_ window: NSWindow, on screen: NSScreen, changeAlpha: Bool = false) {
        if changeAlpha {
            window.alphaValue = 0
        }

        let screenFrame = screen.frame
        window.setFrameOrigin(
            NSPoint(
                x: screenFrame.origin.x + (screenFrame.width / 2) - window.frame.width / 2,
                y: screenFrame.origin.y + screenFrame.height - window.frame.height
            ))
        window.alphaValue = 1
    }

    #if DEBUG
    /// 开发探针：EAVESSPARROW_TRANSFER_PROBE=1 → 起互传会话并打印 URL，60s 后打印收到的文件并退出
    private func runTransferProbeIfRequested() -> Bool {
        guard ProcessInfo.processInfo.environment["EAVESSPARROW_TRANSFER_PROBE"] != nil else { return false }
        Task { @MainActor in
            let s = TransferSession.shared
            s.start()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            print("TRANSFER_URL=\(s.url?.absoluteString ?? "START_FAILED host=\(s.host) err=\(s.lastError ?? "")")")
            fflush(stdout)
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            print("TRANSFER_RECEIVED=\(s.receivedNames)")
            fflush(stdout)
            exit(0)
        }
        return true
    }

    /// 开发探针：EAVESSPARROW_LYRICS_PROBE="[lrclib:]标题|歌手|时长秒" → 打印解析结果后退出
    private func runLyricsProbeIfRequested() -> Bool {
        if let cand = ProcessInfo.processInfo.environment["EAVESSPARROW_LYRICS_CANDIDATES"] {
            let cp = cand.split(separator: "|").map(String.init)
            Task { @MainActor in
                let mgr = LyricsManager.shared
                mgr.searchCandidates(title: cp.count > 0 ? cp[0] : "", artist: cp.count > 1 ? cp[1] : "", duration: 269)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                let res = mgr.searchResults
                print("CANDIDATES count=\(res.count)")
                for c in res.prefix(6) {
                    print("  [\(c.source)] \(c.lyrics.idTags[.title] ?? "-") / \(c.lyrics.idTags[.artist] ?? "-") lines=\(c.lyrics.lines.count)")
                }
                if let first = res.first {
                    mgr.apply(first)
                    print("APPLY source=\(mgr.source) lines=\(mgr.lyrics?.lines.count ?? 0)")
                }
                exit(0)
            }
            return true
        }
        guard let spec = ProcessInfo.processInfo.environment["EAVESSPARROW_LYRICS_PROBE"] else { return false }
        if let dir = ProcessInfo.processInfo.environment["EAVESSPARROW_SET_LOCAL_DIR"] {
            let url = URL(fileURLWithPath: dir)
            if let d = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                Defaults[.lyricsLocalFolderBookmark] = d
                Defaults[.lyricsLocalFolderName] = url.lastPathComponent
                print("set bookmark ok bytes=\(d.count)")
            } else {
                print("set bookmark FAILED")
            }
        }
        var parts = spec.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        var lrclibOnly = false
        if parts.first == "lrclib" {
            lrclibOnly = true
            parts.removeFirst()
        }
        let title = parts.count > 0 ? parts[0] : ""
        let artist = parts.count > 1 ? parts[1] : ""
        let dur = parts.count > 2 ? (Double(parts[2]) ?? 0) : 0
        Task { @MainActor in
            let mgr = LyricsManager.shared
            if lrclibOnly {
                mgr.searchLRCLIBOnly(title: title, artist: artist, duration: dur)
            } else {
                mgr.search(title: title, artist: artist, duration: dur)
            }
            var waited = 0.0
            while mgr.isLoading && waited < 15 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                waited += 0.2
            }
            if let lrc = mgr.lyrics {
                print("LYRICSPROBE source=\(mgr.source) lines=\(lrc.lines.count) ti=\(lrc.idTags[.title] ?? "-") ar=\(lrc.idTags[.artist] ?? "-")")
                for line in lrc.lines.prefix(8) {
                    print(String(format: "  %7.2f  %@", line.position, line.content))
                }
                print("LYRICSPROBE_OK")
            } else {
                print("LYRICSPROBE_NONE source=\(mgr.source)")
            }
            exit(0)
        }
        return true
    }
    #endif

    #if DEBUG
    /// 开发演示：EAVESSPARROW_LYRICS_DEMO="歌名|歌手|时长秒" 注入一条"正在播放"假状态并打开刘海，用于截屏验收（仅 DEBUG）
    private func runLyricsDemoIfRequested() {
        guard let spec = ProcessInfo.processInfo.environment["EAVESSPARROW_LYRICS_DEMO"] else { return }
        let parts = spec.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let title = parts.count > 0 ? parts[0] : ""
        let artist = parts.count > 1 ? parts[1] : ""
        let dur = parts.count > 2 ? (Double(parts[2]) ?? 0) : 0
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let mm = MusicManager.shared
            mm.songTitle = title
            mm.artistName = artist
            mm.album = ""
            mm.songDuration = dur
            mm.elapsedTime = 30
            mm.timestampDate = Date()
            mm.isPlaying = true
            mm.isPlayerIdle = false
            LyricsManager.shared.search(title: title, artist: artist, duration: dur)
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            self.vm.open()
            // 模拟进度推进（防止真实 NowPlaying 空状态把 isPlaying 盖掉）
            for i in 0..<120 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                mm.isPlaying = true
                mm.isPlayerIdle = false
                mm.elapsedTime = 30 + Double(i) * 0.5
                mm.timestampDate = Date()
                if ProcessInfo.processInfo.environment["EAVESSPARROW_DEMO_TINT"] != nil {
                    mm.avgColor = NSColor(calibratedRed: 0.25, green: 0.85, blue: 1.0, alpha: 1)
                }
            }
        }
    }
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        AppTheme.apply(Defaults[.appTheme])
        if let tab = ProcessInfo.processInfo.environment["EAVESSPARROW_OPEN_SETTINGS"] {
            // dev/test hook: EAVESSPARROW_OPEN_SETTINGS=Cast → 启动后打开设置窗口并切到指定页
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                let target = tab.isEmpty ? "Cast" : tab
                SettingsView.pendingTab = target
                SettingsWindowController.shared.showWindow()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    NotificationCenter.default.post(name: SettingsView.switchTabNotification, object: target)
                }
            }
        }
        // 启动后静默检查并升级已安装插件（lvguo-core / live 等；不动主程序）
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            let updated = await PluginInstaller.shared.autoUpdateOutdatedPlugins()
            if !updated.isEmpty {
                Log.shared.info("plugin auto-update finished: \(updated.map(\.rawValue).joined(separator: ","))")
            }
        }
        // 启动 5s 后静默安装缺失的功能插件（feature-notes / feature-todo / feature-clipboard，M3 T3.5）
        if Defaults[.featurePluginsAutoInstall] {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                // 只在 catalog 有条目时才自动装（P2 messauto 未发布前不误报失败）
                let cat = (try? await PluginInstaller.shared.catalog()) ?? [:]
                for kind in PluginKind.featureKinds where !PluginStore.shared.isInstalled(kind) {
                    guard cat[kind.rawValue] != nil else { continue }
                    // 用户明确移除过的插件不再自动装回（手动在插件页点「安装」才装）
                    guard !Defaults[.featurePluginsDeclined].contains(kind.rawValue) else {
                        Log.shared.info("feature plugin auto-install skipped (removed by user): \(kind.rawValue)")
                        continue
                    }
                    Log.shared.info("feature plugin auto-install: \(kind.rawValue)")
                    await PluginInstaller.shared.install(kind)
                }
            }
        }
        // 周期性插件检查（每 6 小时；env EAVESSPARROW_PLUGIN_CHECK_INTERVAL 可覆盖秒数，测试用）
        Task { @MainActor in
            let interval = Double(ProcessInfo.processInfo.environment["EAVESSPARROW_PLUGIN_CHECK_INTERVAL"] ?? "") ?? (6 * 3600)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(max(5, interval)))
                let updated = await PluginInstaller.shared.autoUpdateOutdatedPlugins()
                if !updated.isEmpty {
                    Log.shared.info("plugin periodic auto-update finished: \(updated.map(\.rawValue).joined(separator: ","))")
                }
                if Defaults[.featurePluginsAutoInstall] {
                    let cat = (try? await PluginInstaller.shared.catalog()) ?? [:]
                    for kind in PluginKind.featureKinds where !PluginStore.shared.isInstalled(kind) {
                        guard cat[kind.rawValue] != nil,
                              !Defaults[.featurePluginsDeclined].contains(kind.rawValue) else { continue }
                        Log.shared.info("feature plugin periodic auto-install: \(kind.rawValue)")
                        await PluginInstaller.shared.install(kind)
                    }
                }
            }
        }
        if ProcessInfo.processInfo.environment["EAVESSPARROW_OPEN_MESSAGES"] == "1" {
            // dev/test hook: EAVESSPARROW_OPEN_MESSAGES=1 → 启动后自动打开消息窗口
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                MessageWindowController.shared.show()
            }
        }
        if let tabRaw = ProcessInfo.processInfo.environment["EAVESSPARROW_OPEN_TAB"], !tabRaw.isEmpty {
            // dev/test hook: EAVESSPARROW_OPEN_TAB=shelf|clipboard|home|todo|notes|cast → 启动后自动打开刘海对应 tab
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                switch tabRaw {
                case "shelf": self.openNotch(view: .shelf)
                case "clipboard": self.openNotch(view: .clipboard)
                case "home": self.openNotch(view: .home)
                case "todo": self.openNotch(view: .todo)
                case "notes": self.openNotch(view: .notes)
                case "cast": self.openNotch(view: .cast)
                default: break
                }
            }
        }
        if let pv = ProcessInfo.processInfo.environment["EAVESSPARROW_PLUGIN_TEST"], !pv.isEmpty {
            // self-test hook: EAVESSPARROW_PLUGIN_TEST=libmpv|cast-receiver|all → 自动下载安装插件并打日志
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                let kinds: [PluginKind] = pv == "all" ? PluginKind.allCases : (PluginKind(rawValue: pv).map { [$0] } ?? [])
                for k in kinds {
                    await PluginInstaller.shared.install(k)
                    Log.shared.info("plugin test \(k.rawValue): installed=\(PluginInstaller.shared.installed[k] ?? "nil") state=\(PluginInstaller.shared.state(k))")
                }
            }
        }
        if let pt = ProcessInfo.processInfo.environment["EAVESSPARROW_PERM_TEST"], !pt.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                for name in pt.split(separator: ",").map(String.init) {
                    if let kind = PermKind(rawValue: name) {
                        await PermissionsCenterModel.shared.request(kind)
                    }
                }
                await PermissionsCenterModel.shared.refresh()
                let desc = PermissionsCenterModel.shared.states.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: ",")
                Log.shared.info("perm test: \(desc)")
            }
        }
        if let v = ProcessInfo.processInfo.environment["EAVESSPARROW_LOGINITEM_TEST"], !v.isEmpty {
            let on = (v == "1" || v.lowercased() == "on" || v.lowercased() == "true")
            let ok = LaunchAtLoginManager.setEnabled(on)
            Log.shared.info("login item test: setEnabled(\(on)) -> \(ok); isEnabled=\(LaunchAtLoginManager.isEnabled)")
        }
        // 通知中心代理：前台也显示横幅 + 点击通知跳对应功能
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        Task { @MainActor in
            DesktopLyricsWindowController.shared.start()
            MenuBarLyricsController.shared.start()
            MenuBarLyricsModel.shared.start()
            TouchBarLyricsController.shared.start()
            registerLyricsShortcuts()
            ClipboardMonitor.shared.start()
            // self-test hooks: EAVESSPARROW_TODO_TEST="待办 明天 9:00" / EAVESSPARROW_NOTE_TEST="记事内容"
            if let t = ProcessInfo.processInfo.environment["EAVESSPARROW_TODO_TEST"], !t.isEmpty {
                await TodoManager.shared.requestAccessIfNeeded()
                _ = TodoManager.shared.add(t)
            }
            if let t = ProcessInfo.processInfo.environment["EAVESSPARROW_NOTE_TEST"], !t.isEmpty {
                _ = QuickNoteStore.shared.add(t)
            }
        }
        // 投屏接收（融合幕投 Macast Next 的 AppModel：DLNA / LocalSend / 播放器）
        Task { @MainActor in
            AppModel.shared.startIfNeeded()
        }
        // 验证码插件（MessAuto 复刻）：按设置启停监听（默认关）
        Task { @MainActor in
            MessAutoManager.shared.applySettings()
        }
        // 待办日历同步（P2：开关开着时启动同步一次）
        Task { @MainActor in
            TodoCalendarSync.runIfEnabled()
        }
        #if DEBUG
        if runTransferProbeIfRequested() { return }
        if runLyricsProbeIfRequested() { return }
        runLyricsDemoIfRequested()
        #endif

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenConfigurationDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        notifTokens.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.selectedScreenChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.adjustWindowPosition(changeAlpha: true)
                self?.setupDragDetectors()
            }
        })
        notifTokens.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.notchHeightChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.adjustWindowPosition()
                self?.setupDragDetectors()
            }
        })
        notifTokens.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.automaticallySwitchDisplayChanged, object: nil, queue: nil
        ) { [weak self] _ in
            guard let self = self, let window = self.window else { return }
            Task { @MainActor in
                window.alphaValue = self.coordinator.selectedScreenUUID == self.coordinator.preferredScreenUUID ? 1 : 0
            }
        })
        notifTokens.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.showOnAllDisplaysChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.cleanupWindows(shouldInvert: true)
                self.adjustWindowPosition(changeAlpha: true)
                self.setupDragDetectors()
            }
        })
        notifTokens.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.expandedDragDetectionChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.setupDragDetectors()
            }
        })

        // Use closure-based observers for DistributedNotificationCenter and keep tokens for removal
        screenLockedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(rawValue: "com.apple.screenIsLocked"),
            object: nil, queue: .main) { [weak self] notification in
                Task { @MainActor in
                    self?.onScreenLocked(notification)
                }
        }

        screenUnlockedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(rawValue: "com.apple.screenIsUnlocked"),
            object: nil, queue: .main) { [weak self] notification in
                Task { @MainActor in
                    self?.onScreenUnlocked(notification)
                }
        }

        KeyboardShortcuts.onKeyDown(for: .quickNote) {
            Task { @MainActor in
                QuickInputWindowController.shared.show(kind: .note) { text, _ in
                    _ = QuickNoteStore.shared.add(text)
                }
            }
        }

        KeyboardShortcuts.onKeyDown(for: .quickTodo) {
            Task { @MainActor in
                QuickInputWindowController.shared.show(kind: .todo) { text, due in
                    _ = TodoManager.shared.add(text, due: due)
                }
            }
        }

        KeyboardShortcuts.onKeyDown(for: .clipboardHistory) { [weak self] in
            Task { @MainActor in
                guard let self = self else { return }
                self.coordinator.currentView = .clipboard
                self.vm.open()
            }
        }

        KeyboardShortcuts.onKeyDown(for: .toggleSneakPeek) { [weak self] in
            guard let self = self else { return }
            if Defaults[.sneakPeekStyles] == .inline {
                let newStatus = !self.coordinator.expandingView.show
                self.coordinator.toggleExpandingView(status: newStatus, type: .music)
            } else {
                self.coordinator.toggleSneakPeek(
                    status: !self.coordinator.sneakPeek.show,
                    type: .music,
                    duration: 3.0
                )
            }
        }

        KeyboardShortcuts.onKeyDown(for: .toggleNotchOpen) { [weak self] in
            Task { [weak self] in
                guard let self = self else { return }

                let mouseLocation = NSEvent.mouseLocation

                var viewModel = self.vm

                if Defaults[.showOnAllDisplays] {
                    for screen in NSScreen.screens {
                        if screen.frame.contains(mouseLocation) {
                            if let uuid = screen.displayUUID, let screenViewModel = self.viewModels[uuid] {
                                viewModel = screenViewModel
                                break
                            }
                        }
                    }
                }

                self.closeNotchTask?.cancel()
                self.closeNotchTask = nil

                switch viewModel.notchState {
                case .closed:
                    await MainActor.run {
                        viewModel.open()
                    }

                    let task = Task { [weak viewModel] in
                        do {
                            try await Task.sleep(for: .seconds(3))
                            await MainActor.run {
                                viewModel?.close()
                            }
                        } catch { }
                    }
                    self.closeNotchTask = task
                case .open:
                    await MainActor.run {
                        viewModel.close()
                    }
                }
            }
        }

        if !Defaults[.showOnAllDisplays] {
            let viewModel = self.vm
            let window = createEavesSparrowWindow(
                for: NSScreen.main ?? NSScreen.screens.first!, with: viewModel)
            self.window = window
            adjustWindowPosition(changeAlpha: true)
        } else {
            adjustWindowPosition(changeAlpha: true)
        }

        setupDragDetectors()

        if coordinator.firstLaunch {
            DispatchQueue.main.async {
                self.showOnboardingWindow()
            }
            playWelcomeSound()
        } else if MusicManager.shared.isNowPlayingDeprecated
            && Defaults[.mediaController] == .nowPlaying
        {
            DispatchQueue.main.async {
                self.showOnboardingWindow(step: .musicPermission)
            }
        }

        previousScreens = NSScreen.screens
    }

    /// 打开刘海面板并切到指定 tab（通知点击等外部入口用）；3 秒后自动收起
    @MainActor
    func openNotch(view: NotchViews? = nil) {
        if let view { coordinator.currentView = view }
        var viewModel = self.vm
        if Defaults[.showOnAllDisplays] {
            let mouseLocation = NSEvent.mouseLocation
            for screen in NSScreen.screens {
                if screen.frame.contains(mouseLocation), let uuid = screen.displayUUID, let m = self.viewModels[uuid] {
                    viewModel = m
                    break
                }
            }
        }
        closeNotchTask?.cancel()
        closeNotchTask = nil
        viewModel.open()
        closeNotchTask = Task { [weak viewModel] in
            do {
                try await Task.sleep(for: .seconds(3))
                await MainActor.run { viewModel?.close() }
            } catch { }
        }
    }

    func playWelcomeSound() {
        let audioPlayer = AudioPlayer()
        audioPlayer.play(fileName: "eavesparrow", fileExtension: "m4a")
    }

    func deviceHasNotch() -> Bool {
        if #available(macOS 12.0, *) {
            for screen in NSScreen.screens {
                if screen.safeAreaInsets.top > 0 {
                    return true
                }
            }
        }
        return false
    }

    @objc func screenConfigurationDidChange() {
        let currentScreens = NSScreen.screens

        let screensChanged =
            currentScreens.count != previousScreens?.count
            || Set(currentScreens.compactMap { $0.displayUUID })
                != Set(previousScreens?.compactMap { $0.displayUUID } ?? [])
            || Set(currentScreens.map { $0.frame }) != Set(previousScreens?.map { $0.frame } ?? [])

        previousScreens = currentScreens

        if screensChanged {
            DispatchQueue.main.async { [weak self] in
                self?.cleanupWindows()
                self?.adjustWindowPosition()
                self?.setupDragDetectors()
            }
        }
    }

    @objc func adjustWindowPosition(changeAlpha: Bool = false) {
        if Defaults[.showOnAllDisplays] {
            let currentScreenUUIDs = Set(NSScreen.screens.compactMap { $0.displayUUID })

            // Remove windows for screens that no longer exist
            for uuid in windows.keys where !currentScreenUUIDs.contains(uuid) {
                if let window = windows[uuid] {
                    window.close()
                    NotchSpaceManager.shared.notchSpace.windows.remove(window)
                    windows.removeValue(forKey: uuid)
                    viewModels.removeValue(forKey: uuid)
                }
            }

            // Create or update windows for all screens
            for screen in NSScreen.screens {
                guard let uuid = screen.displayUUID else { continue }
                
                if windows[uuid] == nil {
                    let viewModel = EavesSparrowViewModel(screenUUID: uuid)
                    let window = createEavesSparrowWindow(for: screen, with: viewModel)

                    windows[uuid] = window
                    viewModels[uuid] = viewModel
                }

                if let window = windows[uuid], let viewModel = viewModels[uuid] {
                    positionWindow(window, on: screen, changeAlpha: changeAlpha)

                    if viewModel.notchState == .closed {
                        viewModel.close()
                    }
                }
            }
        } else {
            let selectedScreen: NSScreen

            if let preferredScreen = NSScreen.screen(withUUID: coordinator.preferredScreenUUID ?? "") {
                coordinator.selectedScreenUUID = coordinator.preferredScreenUUID ?? ""
                selectedScreen = preferredScreen
            } else if Defaults[.automaticallySwitchDisplay], let mainScreen = NSScreen.main,
                      let mainUUID = mainScreen.displayUUID {
                coordinator.selectedScreenUUID = mainUUID
                selectedScreen = mainScreen
            } else {
                if let window = window {
                    window.alphaValue = 0
                }
                return
            }

            vm.screenUUID = selectedScreen.displayUUID
            vm.notchSize = getClosedNotchSize(screenUUID: selectedScreen.displayUUID)

            if window == nil {
                window = createEavesSparrowWindow(for: selectedScreen, with: vm)
            }

            if let window = window {
                positionWindow(window, on: selectedScreen, changeAlpha: changeAlpha)

                if vm.notchState == .closed {
                    vm.close()
                }
            }
        }
    }

    @objc func togglePopover(_ sender: Any?) {
        if window?.isVisible == true {
            window?.orderOut(nil)
        } else {
            window?.orderFrontRegardless()
        }
    }

    @objc func showMenu() {
        statusItem?.menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc func quitAction() {
        NSApplication.shared.terminate(self)
    }

    private func showOnboardingWindow(step: OnboardingStep = .welcome) {
        if onboardingWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.center()
            window.title = "Onboarding"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.contentView = NSHostingView(
                rootView: OnboardingView(
                    step: step,
                    onFinish: {
                        window.orderOut(nil)
//                        NSApp.setActivationPolicy(.accessory)
                        window.close()
                        NSApp.deactivate()
                    },
                    onOpenSettings: {
                        window.close()
                        SettingsWindowController.shared.showWindow()
                    }
                ))
            window.isRestorable = false
            window.identifier = NSUserInterfaceItemIdentifier("OnboardingWindow")

            onboardingWindowController = NSWindowController(window: window)
        }

//        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindowController?.window?.makeKeyAndOrderFront(nil)
        onboardingWindowController?.window?.orderFrontRegardless()
    }
}

extension Notification.Name {
    static let selectedScreenChanged = Notification.Name("SelectedScreenChanged")
    static let notchHeightChanged = Notification.Name("NotchHeightChanged")
    static let showOnAllDisplaysChanged = Notification.Name("showOnAllDisplaysChanged")
    static let automaticallySwitchDisplayChanged = Notification.Name("automaticallySwitchDisplayChanged")
    static let expandedDragDetectionChanged = Notification.Name("expandedDragDetectionChanged")
}

extension CGRect: @retroactive Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(origin.x)
        hasher.combine(origin.y)
        hasher.combine(size.width)
        hasher.combine(size.height)
    }

    public static func == (lhs: CGRect, rhs: CGRect) -> Bool {
        return lhs.origin == rhs.origin && lhs.size == rhs.size
    }
}
