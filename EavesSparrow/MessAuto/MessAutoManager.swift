//
//  MessAutoManager.swift
//  eavesparrow
//
//  验证码插件总控：
//    三个监听源（信息 / 邮件 / 通知中心）→ CodeParser → 投递（悬浮窗 / 自动粘贴 / 直输 / 回车）
//  按 Defaults 启停监听；同码短时去重；维护「自检」状态。
//

import Foundation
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

    private init() {}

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
