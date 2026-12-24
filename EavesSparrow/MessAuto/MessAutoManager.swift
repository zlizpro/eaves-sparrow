//
//  MessAutoManager.swift
//  eavesparrow
//
//  验证码插件总控：
//    三个监听源（信息 / 邮件 / 通知中心）→ CodeParser → 投递（悬浮窗 / 自动粘贴 / 直输 / 回车）
//  按 Defaults 启停监听；同码短时去重；维护「自检」状态。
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

    private let messagesMonitor = MessagesMonitor()
    private let mailMonitor = MailMonitor()
    private let notificationMonitor = NotificationMonitor()

    private var messagesRunning = false
    private var mailRunning = false
    private var notificationsRunning = false

    private var lastReadAt: Date?
    private var lastDelivered: [String: Date] = [:]
    private let dedupeWindow: TimeInterval = 5

    /// 旧版默认关键词迁移：给已存的关键词列表补上新增的同义词（一次性）。
    private static func migrateKeywordsIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "messAutoKeywordsMergedV2") else { return }
        var merged = Defaults[.messAutoKeywords]
        let before = merged
        for kw in CodeParser.defaultKeywords where !merged.contains(kw) { merged.append(kw) }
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
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.zliz.eavesparrow.messauto.debugfstest"),
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.debugSelfTest() }
        }
        #endif
    }

    #if DEBUG
    private var debugWatchers: [FileEventWatcher] = []

    private func debugSelfTest() {
        let tmpDir = NSTemporaryDirectory()
        let w1 = FileEventWatcher(paths: [tmpDir]) { paths in
            Log.shared.info("messauto debug FSEvent tmp: \(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ","))")
        }
        let ok1 = w1.start()
        debugWatchers.append(w1)
        try? "x".write(toFile: tmpDir + "messauto-fsevent-test.txt", atomically: true, encoding: .utf8)
        Log.shared.info("messauto debug FSEvent tmp started=\(ok1) dir=\(tmpDir)")

        let notesDir = (notificationMonitor.dbPath as NSString).deletingLastPathComponent
        let w2 = FileEventWatcher(paths: [notesDir]) { paths in
            Log.shared.info("messauto debug FSEvent notesdir: \(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ","))")
        }
        let ok2 = w2.start()
        debugWatchers.append(w2)
        Log.shared.info("messauto debug FSEvent notesdir started=\(ok2) dir=\(notesDir)")

        let w3 = FileEventWatcher(paths: [notificationMonitor.dbPath]) { paths in
            Log.shared.info("messauto debug FSEvent notefile: \(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ","))")
        }
        debugWatchers.append(w3)
        Log.shared.info("messauto debug FSEvent notefile started=\(w3.start()) path=\(notificationMonitor.dbPath)")

        let parent = (notesDir as NSString).deletingLastPathComponent
        let w4 = FileEventWatcher(paths: [parent]) { paths in
            Log.shared.info("messauto debug FSEvent notesparent: \(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ","))")
        }
        debugWatchers.append(w4)
        Log.shared.info("messauto debug FSEvent notesparent started=\(w4.start()) dir=\(parent)")

        let msgDir = NSHomeDirectory() + "/Library/Messages"
        let w5 = FileEventWatcher(paths: [msgDir]) { paths in
            Log.shared.info("messauto debug FSEvent msgdir: \(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ","))")
        }
        debugWatchers.append(w5)
        Log.shared.info("messauto debug FSEvent msgdir started=\(w5.start())")
        let msgProbe = msgDir + "/messauto-fsevent-test.tmp"
        let wroteMsg = FileManager.default.createFile(atPath: msgProbe, contents: Data("x".utf8))
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { try? FileManager.default.removeItem(atPath: msgProbe) }
        Log.shared.info("messauto debug msgdir probe wrote=\(wroteMsg)")

        let mailDir = NSHomeDirectory() + "/Library/Mail/V10"
        let w6 = FileEventWatcher(paths: [mailDir]) { paths in
            Log.shared.info("messauto debug FSEvent maildir: \(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ","))")
        }
        debugWatchers.append(w6)
        Log.shared.info("messauto debug FSEvent maildir started=\(w6.start())")
        let mailProbe = mailDir + "/messauto-fsevent-test.tmp"
        let wroteMail = FileManager.default.createFile(atPath: mailProbe, contents: Data("x".utf8))
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { try? FileManager.default.removeItem(atPath: mailProbe) }
        Log.shared.info("messauto debug maildir probe wrote=\(wroteMail)")
    }

    private func debugPoll() {
        let n = notificationMonitor.poll()
        Log.shared.info("messauto debug: notification poll → \(n.count) 条")
        let m = messagesMonitor.poll()
        Log.shared.info("messauto debug: messages poll → \(m.count) 条")
        Log.shared.info("messauto debug: watchers msgs=\(messagesRunning) mail=\(mailRunning) notes=\(notificationsRunning)")
        refreshDiagnostics()
    }

    private func debugShow(code: String, source: String) {
        FloatingCodePanelController.shared.show(code: code, source: source,
                                                autoEnter: Defaults[.messAutoAutoEnter])
    }
    #endif

    // MARK: - 设置同步

    /// 开/关总开关与各监听项（App 启动、设置页改动时调用）。
    func applySettings() {
        guard Defaults[.messAutoEnabled] else {
            stopAll()
            refreshDiagnostics()
            return
        }
        if Defaults[.messAutoListenMessages] { startMessages() } else { stopMessages() }
        if Defaults[.messAutoListenMail] { startMail() } else { stopMail() }
        if Defaults[.messAutoListenNotifications] { startNotifications() } else { stopNotifications() }
        refreshDiagnostics()
    }

    private func stopAll() {
        stopMessages()
        stopMail()
        stopNotifications()
    }

    // MARK: - 信息（Messages）

    private func startMessages() {
        guard !messagesRunning else { return }
        messagesRunning = true
        messagesMonitor.onMessages = { [weak self] messages in
            Task { @MainActor in
                guard let self else { return }
                self.noteRead()
                for m in messages { self.process(text: m.body, source: "iMessage") }
            }
        }
        messagesMonitor.onLog = { s in Log.shared.info("messauto: \(s)") }
        if !messagesMonitor.start() {
            messagesRunning = false
            Log.shared.info("messauto: messages watcher failed to start")
        }
    }

    private func stopMessages() {
        messagesMonitor.stop()
        messagesRunning = false
    }

    // MARK: - 邮件（Apple Mail）

    private func startMail() {
        guard !mailRunning else { return }
        mailRunning = true
        mailMonitor.onMailText = { [weak self] text in
            Task { @MainActor in
                guard let self else { return }
                self.noteRead()
                self.process(text: text, source: "Mail")
            }
        }
        mailMonitor.onLog = { s in Log.shared.info("messauto: \(s)") }
        if !mailMonitor.start() {
            mailRunning = false
            Log.shared.info("messauto: mail watcher failed to start")
        }
    }

    private func stopMail() {
        mailMonitor.stop()
        mailRunning = false
    }

    // MARK: - 通知中心

    private func startNotifications() {
        guard !notificationsRunning else { return }
        notificationsRunning = true
        notificationMonitor.onNotifications = { [weak self] items in
            Task { @MainActor in
                guard let self else { return }
                self.noteRead()
                for item in items {
                    self.process(text: item.searchableText, source: L.t("通知", "Notification"))
                }
            }
        }
        notificationMonitor.onLog = { s in Log.shared.info("messauto: \(s)") }
        if !notificationMonitor.start() {
            notificationsRunning = false
            Log.shared.info("messauto: notification watcher failed to start")
        }
    }

    private func stopNotifications() {
        notificationMonitor.stop()
        notificationsRunning = false
    }

    // MARK: - 解析 + 投递

    private func process(text: String, source: String) {
        guard let code = CodeParser.extract(from: text,
                                            keywords: Defaults[.messAutoKeywords],
                                            regex: Defaults[.messAutoRegex]) else { return }
        deliver(code: code, source: source)
    }

    private func deliver(code: String, source: String) {
        let now = Date()
        if let last = lastDelivered[code], now.timeIntervalSince(last) < dedupeWindow { return }
        // 去重表只保留窗口内的条目，避免长期运行无限增长
        lastDelivered = lastDelivered.filter { now.timeIntervalSince($0.value) < dedupeWindow }
        lastDelivered[code] = now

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

    private func noteRead() {
        lastReadAt = Date()
        diagnostics.lastReadAt = lastReadAt
    }

    /// 重测三项可读性（信息库 / 邮件目录 / 通知库）并刷新状态。
    func refreshDiagnostics() {
        let messagesReadable = MessagesMonitor.isReadable()
        let mailDir = MailMonitor.latestVersionDirectory(in: MailMonitor.defaultBaseDir)
        let mailReadable = mailDir.map { MailMonitor.isReadable(dir: $0) } ?? false
        let notificationsReadable = NotificationMonitor.isReadable()
        diagnostics = Diagnostics(messagesDBReadable: messagesReadable,
                                  mailDirName: mailDir.map { ($0 as NSString).lastPathComponent },
                                  mailReadable: mailReadable,
                                  notificationsReadable: notificationsReadable,
                                  lastReadAt: lastReadAt)
    }
}
