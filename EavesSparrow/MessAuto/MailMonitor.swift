//
//  MailMonitor.swift
//  eavesparrow
//
//  系统「邮件」(Apple Mail) 源：
//  - 动态探测 ~/Library/Mail/V* 最高版本目录（不写死 V10）
//  - FSEvents 盯该目录，只处理 INBOX.mbox 里的 .emlx（含 .tmp / .partial.emlx 落定后的路径）
//  - 读 .emlx → 手写 MIME 解析 → 纯文本正文 → onMailText 回调
//  - 同一文件（路径+大小+mtime）只处理一次；解析失败跳过不崩
//

import Foundation

final class MailMonitor {
    static let defaultBaseDir = NSHomeDirectory() + "/Library/Mail"

    let baseDir: String
    private(set) var versionDir: String?

    private let queue = DispatchQueue(label: "messauto.mail")
    private var watcher: FileEventWatcher?
    private var processedKeys: Set<String> = []

    /// 纯文本正文回调（在内部队列上调用）
    var onMailText: ((String) -> Void)?
    var onLog: ((String) -> Void)?

    init(baseDir: String = MailMonitor.defaultBaseDir) {
        self.baseDir = baseDir
    }

    deinit { watcher?.stop() }

    /// 探测 ~/Library/Mail 下的最高版本目录（V2→V10…）；找不到返回 nil。
    static func latestVersionDirectory(in baseDir: String) -> String? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: baseDir) else { return nil }
        var best: (Int, String)?
        for name in entries where name.hasPrefix("V") {
            guard let num = Int(name.dropFirst()) else { continue }
            if best == nil || num > best!.0 { best = (num, name) }
        }
        return best.map { (baseDir as NSString).appendingPathComponent($0.1) }
    }

    /// 自检探针：Mail 版本目录是否可读（FDA 生效与否）。
    static func isReadable(dir: String) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: dir)) != nil
    }

    /// 开始监听。回调在内部串行队列上执行。
    @discardableResult
    func start() -> Bool {
        guard watcher == nil else { return true }
        let dir = Self.latestVersionDirectory(in: baseDir) ?? baseDir
        versionDir = dir
        onLog?("Mail 数据目录: \(dir)")
        let w = FileEventWatcher(paths: [dir]) { [weak self] paths in
            guard let self else { return }
            self.queue.async { [weak self] in
                guard let self else { return }
                for raw in paths { self.consider(raw) }
            }
        }
        watcher = w
        return w.start()
    }

    func stop() {
        watcher?.stop()
        watcher = nil
    }

    /// 事件路径 → 规范化 → 过滤（只认收件箱 .mbox 里的 .emlx）→ 处理。
    func consider(_ rawPath: String) {
        var path = rawPath
        if path.hasSuffix(".tmp") { path = String(path.dropLast(4)) }
        if path.hasSuffix(".partial.emlx") { path = String(path.dropLast(".partial.emlx".count)) + ".emlx" }
        guard path.hasSuffix(".emlx"), Self.isInboxPath(path) else { return }
        process(path: path)
    }

    /// 是否收件箱内的 .emlx：兼容本地化邮箱名（INBOX.mbox / 收件箱.mbox / 收件匣.mbox …），
    /// 排除垃圾箱 / 废纸篓 / 已发送 / 草稿等（中英文常名）。
    static func isInboxPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        guard lower.contains(".mbox/") else { return false }
        let excluded = ["junk", "spam", "deleted", "trash", "sent", "draft", "outbox", "archive",
                        "垃圾", "已删除", "已刪除", "废纸", "廢紙", "寄件", "草稿", "归档", "封存"]
        return !excluded.contains { lower.contains($0) }
    }

    /// 读一封 .emlx → Subject + 纯文本正文 → 回调。同一文件（路径+大小+mtime）只处理一次。
    @discardableResult
    func process(path: String) -> String? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
        // FSEvents 给的是规范路径（/private/var/...），测试里直接传 /var/... —— 统一解析符号链接再当 key
        let canonical = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let key = "\(canonical)#\(size)#\(mtime)"
        if processedKeys.contains(key) { return nil }
        if processedKeys.count >= 500 { processedKeys.removeAll(keepingCapacity: true) }
        processedKeys.insert(key)

        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let body = EmlxParser.plainText(from: data) ?? ""
        let subject = EmlxParser.messageData(from: data).flatMap { MIMEParser.subject(from: $0) } ?? ""
        // 很多验证码邮件关键词只在主题里（正文只有数字）：主题 + 正文一起交给 CodeParser
        let parts = [subject, body].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !parts.isEmpty else { return nil }
        let text = parts.joined(separator: "\n")
        onMailText?(text)
        return text
    }
}
