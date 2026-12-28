//
//  MessAutoManager.swift
//  eavesparrow
//
//  P2-1 M3: 验证码监听/解析逻辑已移入特性插件 feature-messauto（MacPluginKit，dylib）。
//  本文件 = 宿主侧门面（API 与抽取前一致）：
//    配置写 config.json → 插件 apply；1s poll 取新验证码 → 投递（悬浮窗 / 自动粘贴 / 直输 / 回车，仍在宿主）。
//

import Foundation
import AppKit
import Combine
import Defaults

@MainActor
final class MessAutoManager: ObservableObject {
    static let shared = MessAutoManager()

    struct Diagnostics: Equatable {
        var messagesDBReadable = false
        var mailDirName: String?
        var mailReadable = false
        var notificationsReadable = false
        var lastReadAt: Date?
    }

    @Published private(set) var diagnostics = Diagnostics()

    private var pollTimer: Timer?
    private var pollBusy = false

    /// 旧版默认关键词迁移：给已存的关键词列表补上新增的同义词（一次性）。
    private static func migrateKeywordsIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "messAutoKeywordsMergedV2") else { return }
        var merged = Defaults[.messAutoKeywords]
        let before = merged
        for kw in MessAutoDefaults.defaultKeywords where !merged.contains(kw) { merged.append(kw) }
        if merged != before { Defaults[.messAutoKeywords] = merged }
        defaults.set(true, forKey: "messAutoKeywordsMergedV2")
    }

    private init() {
        Self.migrateKeywordsIfNeeded()
        FloatingCodePanelController.shared.onAction = { s in Log.shared.info("messauto action: \(s)") }
        #if DEBUG
        // 调试钩子（仅 Debug 构建）：命令行发一条分布式通知即可在真机上弹悬浮窗，用于验证点击/直输链路。
        //   DistributedNotificationCenter.default().postNotificationName(
        //       Notification.Name("com.zliz.eavesparrow.messauto.debug"),
        //       object: nil, userInfo: ["code": "123456", "source": "iMessage"], deliverImmediately: true)
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.zliz.eavesparrow.messauto.debug"),
            object: nil, queue: .main
        ) { [weak self] note in
            let info = note.userInfo as? [String: String] ?? [:]
            let code = info["code"] ?? "123456"
            let source = info["source"] ?? "iMessage"
            Task { @MainActor [weak self] in
                self?.debugShow(code: code, source: source)
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.zliz.eavesparrow.messauto.debugpoll"),
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.debugPoll() }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.zliz.eavesparrow.messauto.debugtype"),
            object: nil, queue: .main
        ) { note in
            let info = note.userInfo as? [String: String] ?? [:]
            let code = info["code"] ?? "135579"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "-"
                Log.shared.info("messauto debugtype: firing front=\(front) appActive=\(NSApp.isActive) trusted=\(MessAutoDelivery.isAccessibilityTrusted)")
                MessAutoDelivery.typeText(code)
            }
        }
        #endif
    }

    // MARK: - 设置同步

    /// 开/关总开关与各监听项（App 启动、设置页改动时调用）。
    func applySettings() {
        guard FeatureRuntime.shared.isAvailable(.featureMessauto) else {
            // 插件未装：不监听、清状态（侧栏项此时也是隐藏的）
            stopPolling()
            diagnostics = Diagnostics()
            return
        }
        FeatureRuntime.shared.writeMessautoConfig()
        _ = FeatureRuntime.shared.call(.featureMessauto, ["op": "apply"])
        if Defaults[.messAutoEnabled] {
            startPolling()
        } else {
            stopPolling()
        }
        refreshDiagnostics()
    }

    // MARK: - poll（1s 拉取，事件输出 = 拉模式）

    private func startPolling() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.pollOnce() }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollOnce() {
        guard !pollBusy else { return }
        pollBusy = true
        // 插件调用放后台线程（别在主线程做 IPC/JSON）；结果回主线程投递
        Task.detached(priority: .utility) { [weak self] in
            let res = FeatureRuntime.shared.call(.featureMessauto, ["op": "poll"])
            await MainActor.run {
                guard let self else { return }
                self.pollBusy = false
                let codes = (res?["codes"] as? [[String: Any]]) ?? []
                for item in codes {
                    guard let code = item["code"] as? String, !code.isEmpty else { continue }
                    let raw = (item["source"] as? String) ?? ""
                    self.deliver(code: code, source: Self.displaySource(raw))
                }
            }
        }
    }

    /// 插件源名 → 界面显示（通知走本地化，与原宿主 L.t("通知","Notification") 一致）
    private static func displaySource(_ raw: String) -> String {
        switch raw {
        case "Notification": return L.t("通知", "Notification")
        default: return raw  // "iMessage" / "Mail"
        }
    }

    // MARK: - 投递（未变：悬浮窗 / 直输 / 剪贴板+粘贴 / 回车）

    private func deliver(code: String, source: String) {
        let autoEnter = Defaults[.messAutoAutoEnter]
        Log.shared.info("messauto: code found (len \(code.count)) from \(source)")

        if Defaults[.messAutoFloatingWindow] {
            FloatingCodePanelController.shared.show(code: code, source: source, autoEnter: autoEnter)
            return
        }
        if Defaults[.messAutoDirectInput] {
            // 键入/回车的等待放后台队列，不阻塞主线程
            DispatchQueue.global(qos: .userInitiated).async {
                MessAutoDelivery.typeText(code)
                if autoEnter {
                    usleep(60_000)
                    MessAutoDelivery.pressReturn()
                }
            }
            return
        }
        MessAutoDelivery.copyToClipboard(code)
        if Defaults[.messAutoAutoPaste] {
            DispatchQueue.global(qos: .userInitiated).async {
                usleep(40_000)
                MessAutoDelivery.pasteWithCommandV()
                if autoEnter {
                    usleep(60_000)
                    MessAutoDelivery.pressReturn()
                }
            }
        } else if autoEnter {
            MessAutoDelivery.pressReturn()
        }
    }

    // MARK: - 自检

    /// 重测三项可读性（信息库 / 邮件目录 / 通知库）并刷新状态。
    func refreshDiagnostics() {
        guard FeatureRuntime.shared.isAvailable(.featureMessauto) else { return }
        Task.detached(priority: .utility) { [weak self] in
            let res = FeatureRuntime.shared.call(.featureMessauto, ["op": "diagnostics"])
            await MainActor.run {
                if let res { self?.applyDiagnostics(res) }
            }
        }
    }

    private func applyDiagnostics(_ d: [String: Any]) {
        var next = Diagnostics()
        next.messagesDBReadable = (d["messagesDBReadable"] as? Bool) ?? false
        next.mailDirName = d["mailDirName"] as? String
        next.mailReadable = (d["mailReadable"] as? Bool) ?? false
        next.notificationsReadable = (d["notificationsReadable"] as? Bool) ?? false
        if let ts = d["lastReadAt"] as? Double { next.lastReadAt = Date(timeIntervalSince1970: ts) }
        diagnostics = next
    }

    #if DEBUG
    private func debugPoll() {
        let res = FeatureRuntime.shared.call(.featureMessauto, ["op": "debug_poll"])
        Log.shared.info("messauto debug: plugin poll → \(res ?? [:])")
        refreshDiagnostics()
    }

    private func debugShow(code: String, source: String) {
        FloatingCodePanelController.shared.show(code: code, source: source,
                                                autoEnter: Defaults[.messAutoAutoEnter])
    }
    #endif
}
