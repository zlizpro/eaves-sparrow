//
//  NotificationMonitor.swift
//  eavesparrow
//
//  通知中心监听源（macOS 未公开的内部存储，字段为观察所得）：
//    ~/Library/Group Containers/group.com.apple.usernoted/db2/db   (macOS 15+)
//    $(DARWIN_USER_DIR)/com.apple.notificationcenter/db2/db        (macOS 14-)
//
//  record 表每行：rec_id（单调递增）、app_id、data（bplist：req.titl/subt/body）、delivered_date。
//  - 跳过 com.apple.Mail / com.apple.MobileSMS（文件源已覆盖）与檐雀自身通知
//  - rec_id 水位 + 启动守卫（读不到就首轮只建水位，不回扫）
//  - 直读只读失败（如 WAL 无 -shm 的只读打不开）时，退化为拷贝 db+wal+shm 快照只读
//  - 兜底：FSEvents 在 usernoted 的 group container 下收不到事件（真机实测 2026-12-24），
//    加 1s 定时轮询（比 size+mtime 签名，变了才查库）
//

import Foundation
import SQLite3

final class NotificationMonitor {
    struct Notification: Equatable {
        let recID: Int64
        let appIdentifier: String
        let title: String
        let subtitle: String
        let body: String
        let deliveredDate: Date?

        /// 合并后的文本（交给 CodeParser 提取验证码）
        var searchableText: String {
            [title, subtitle, body].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    /// 这些 App 的通知不走本源：信息 / 邮件由文件源覆盖；自身通知跳过（全部小写比较）
    static let skippedBundleIDs: Set<String> = [
        "com.apple.mail",
        "com.apple.mobilesms",
        "com.zliz.eavesparrow",
    ]

    static let maxNewRecords = 50

    let dbPath: String
    private let queue = DispatchQueue(label: "messauto.notifications")
    private var lastRecID: Int64 = 0
    private var watermarkReady = false
    private var watcher: FileEventWatcher?
    private var pollTimer: DispatchSourceTimer?
    private var lastDBStamp: String?

    /// 新通知回调（内部队列上调用）
    var onNotifications: (([Notification]) -> Void)?
    var onLog: ((String) -> Void)?

    init(dbPath: String = NotificationMonitor.resolveDefaultDBPath()) {
        self.dbPath = dbPath
    }

    deinit { watcher?.stop() }

    // MARK: - 路径

    static func candidateDBPaths() -> [String] {
        let home = NSHomeDirectory()
        var out: [String] = []
        // macOS 15 Sequoia 及以后
        out.append(home + "/Library/Group Containers/group.com.apple.usernoted/db2/db")
        // macOS 14 及以前：$(getconf DARWIN_USER_DIR)com.apple.notificationcenter/db2/db
        // NSTemporaryDirectory() = <DARWIN_USER_DIR>/T/，父目录即 DARWIN_USER_DIR
        let userDir = (NSTemporaryDirectory() as NSString).deletingLastPathComponent
        out.append(userDir + "/com.apple.notificationcenter/db2/db")
        return out
    }

    static func resolveDefaultDBPath() -> String {
        let candidates = candidateDBPaths()
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? candidates[0]
    }

    var isWatermarkReady: Bool { queue.sync { watermarkReady } }
    var watermark: Int64 { queue.sync { lastRecID } }

    // MARK: - 启停

    @discardableResult
    func start() -> Bool {
        guard watcher == nil else { return true }
        // 水位对齐放在自己的串行队列（不在调用方线程上读 SQLite，避免阻塞主线程）
        queue.async { [weak self] in
            guard let self, !self.watermarkReady else { return }
            if self._establishWatermark() {
                self.onLog?("通知库水位对齐 rec_id=\(self.lastRecID)")
            } else {
                self.onLog?("通知库暂不可读（无完全磁盘访问？）——首轮只建水位，不回扫")
            }
        }
        let dir = (dbPath as NSString).deletingLastPathComponent
        let baseName = (dbPath as NSString).lastPathComponent
        let w = FileEventWatcher(paths: [dir]) { [weak self] paths in
            guard let self else { return }
            self.onLog?("通知库 FSEvent raw: \(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ","))")
            let hit = paths.contains { p in
                let name = (p as NSString).lastPathComponent
                return name == baseName || name == baseName + "-wal" || name == baseName + "-shm"
            }
            guard hit else { return }
            self.queue.async { [weak self] in
                guard let self else { return }
                let items = self._poll()
                if !items.isEmpty { self.onNotifications?(items) }
            }
        }
        watcher = w
        let ok = w.start()
        if !ok { watcher = nil }
        // 轮询兜底（1s）：FSEvents 对 usernoted 容器收不到事件
        pollTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(150))
        timer.setEventHandler { [weak self] in self?.pollTick() }
        timer.resume()
        pollTimer = timer
        return ok
    }

    func stop() {
        pollTimer?.cancel()
        pollTimer = nil
        watcher?.stop()
        watcher = nil
    }

    // MARK: - 轮询兜底

    /// db + -wal + -shm 的 size+mtime 签名；变了才轮询。
    private func dbStamp() -> String? {
        let fm = FileManager.default
        var parts: [String] = []
        for suffix in ["", "-wal", "-shm"] {
            guard let attrs = try? fm.attributesOfItem(atPath: dbPath + suffix) else { continue }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            parts.append("\(suffix):\(size):\(mtime)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "|")
    }

    private var lastEstablishAttempt: Date?

    private func pollTick() {
        if !watermarkReady {
            // 自愈：启动时没有完全磁盘访问 → 授权后不用重启，轮询会逐步补建水位（每 2s 试一次）
            let now = Date()
            if let t = lastEstablishAttempt, now.timeIntervalSince(t) < 2 { return }
            lastEstablishAttempt = now
            if _establishWatermark() {
                onLog?("通知库水位补登 rec_id=\(lastRecID)")
                lastDBStamp = dbStamp()
            }
            return
        }
        let stamp = dbStamp()
        if stamp == lastDBStamp { return }
        lastDBStamp = stamp
        let items = _poll()
        if !items.isEmpty { onNotifications?(items) }
    }

    // MARK: - 自检探针

    /// 通知库是否可读（= 完全磁盘访问是否生效）。
    static func isReadable(dbPath: String = resolveDefaultDBPath()) -> Bool {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return false
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let ok = sqlite3_prepare_v2(db, "SELECT 1 FROM record LIMIT 1;", -1, &stmt, nil) == SQLITE_OK
        if stmt != nil { sqlite3_finalize(stmt) }
        return ok
    }

    // MARK: - 水位

    @discardableResult
    func establishWatermark() -> Bool {
        queue.sync { _establishWatermark() }
    }

    private func _establishWatermark() -> Bool {
        let sql = "SELECT COALESCE(MAX(rec_id), 0) FROM record;"
        if let db = openLive(), let value = Self.querySingleInt64(db, sql) { sqlite3_close(db); return finishEstablish(value) }
        if let db = openLive() { sqlite3_close(db) }
        if let (db, tmp) = openSnapshot() {
            defer {
                sqlite3_close(db)
                try? FileManager.default.removeItem(atPath: tmp)
            }
            if let value = Self.querySingleInt64(db, sql) { return finishEstablish(value) }
        }
        return false
    }

    private func finishEstablish(_ value: Int64) -> Bool {
        lastRecID = value
        watermarkReady = true
        return true
    }

    // MARK: - 读取

    @discardableResult
    func poll() -> [Notification] {
        queue.sync { _poll() }
    }

    private func _poll() -> [Notification] {
        if !watermarkReady {
            if _establishWatermark() {
                onLog?("通知库水位补建成功 rec_id=\(lastRecID)，跳过本轮历史通知")
            }
            return []
        }
        if let db = openLive() {
            defer { sqlite3_close(db) }
            if let result = queryNew(from: db) { return result }
            onLog?("通知库 queryNew(live) 失败")
        } else {
            onLog?("通知库 openLive 失败")
        }
        if let (db, tmp) = openSnapshot() {
            defer {
                sqlite3_close(db)
                try? FileManager.default.removeItem(atPath: tmp)
            }
            if let result = queryNew(from: db) { return result }
        }
        return []
    }

    /// 读一批新记录（rec_id > 水位，最多 50 条）；出错返回 nil。
    private func queryNew(from db: OpaquePointer) -> [Notification]? {
        let sql = """
            SELECT r.rec_id, COALESCE(a.identifier, ''), r.data, r.delivered_date
            FROM record r LEFT JOIN app a ON r.app_id = a.app_id
            WHERE r.rec_id > ? ORDER BY r.rec_id ASC LIMIT ?;
            """
        guard let stmt = Self.prepare(db, sql) else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, lastRecID)
        sqlite3_bind_int(stmt, 2, Int32(Self.maxNewRecords))

        var out: [Notification] = []
        var maxRecID = lastRecID
        var rawCount = 0, skipped = 0, parseFail = 0
        var appIDs: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rawCount += 1
            let recID = sqlite3_column_int64(stmt, 0)
            if recID > maxRecID { maxRecID = recID }
            let appID = Self.columnText(stmt, 1) ?? ""
            let data = Self.columnData(stmt, 2)
            let delivered: Double? = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 3)

            guard !Self.skippedBundleIDs.contains(appID.lowercased()) else { skipped += 1; continue }
            guard let data, let fields = Self.parsePlist(data) else {
                parseFail += 1
                appIDs.append("?\(appID)(data=\(data?.count ?? 0)B)")
                continue
            }
            appIDs.append(appID)
            out.append(Notification(recID: recID,
                                    appIdentifier: appID,
                                    title: fields.title,
                                    subtitle: fields.subtitle,
                                    body: fields.body,
                                    deliveredDate: delivered.map { Date(timeIntervalSinceReferenceDate: $0) }))
        }
        if rawCount > 0 {
            onLog?("通知库 新记录 \(rawCount) 条（有效 \(out.count) · 跳过 \(skipped) · 解析失败 \(parseFail)）app: \(appIDs.joined(separator: ", "))")
        }
        if maxRecID > lastRecID { lastRecID = maxRecID }
        return out
    }

    // MARK: - bplist 解析

    /// 解析 record.data：root = {app, date, req:{titl, subt, body, …}}；
    /// 缺 req 时容忍退到 root 自身；也接受 title/subtitle 别名。无任何文本返回 nil。
    static func parsePlist(_ data: Data) -> (title: String, subtitle: String, body: String)? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let root = plist as? [String: Any] else { return nil }
        let req = (root["req"] as? [String: Any]) ?? root
        let title = stringValue(req["titl"]) ?? stringValue(req["title"]) ?? ""
        let subtitle = stringValue(req["subt"]) ?? stringValue(req["subtitle"]) ?? ""
        let body = stringValue(req["body"]) ?? ""
        guard !(title.isEmpty && subtitle.isEmpty && body.isEmpty) else { return nil }
        return (title, subtitle, body)
    }

    private static func stringValue(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    // MARK: - SQLite 辅助

    private func openLive() -> OpaquePointer? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(db, 500)
        // 验证真能读（WAL 缺 -shm 时 read-only 会在 prepare 阶段失败）
        var stmt: OpaquePointer?
        let ok = sqlite3_prepare_v2(db, "SELECT 1 FROM record LIMIT 1;", -1, &stmt, nil) == SQLITE_OK
        if stmt != nil { sqlite3_finalize(stmt) }
        if !ok {
            sqlite3_close(db)
            return nil
        }
        return db
    }

    /// 拷贝 db + -wal + -shm 到临时目录后只读打开（不动原库）。
    private func openSnapshot() -> (OpaquePointer, String)? {
        let fm = FileManager.default
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("messauto-nt-\(UUID().uuidString)")
        let copyPath = (tmp as NSString).appendingPathComponent("db")
        do {
            try fm.createDirectory(atPath: tmp, withIntermediateDirectories: true)
            try fm.copyItem(atPath: dbPath, toPath: copyPath)
            for suffix in ["-wal", "-shm"] where fm.fileExists(atPath: dbPath + suffix) {
                try fm.copyItem(atPath: dbPath + suffix, toPath: copyPath + suffix)
            }
        } catch {
            try? fm.removeItem(atPath: tmp)
            return nil
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(copyPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let opened = db else {
            if let db { sqlite3_close(db) }
            try? fm.removeItem(atPath: tmp)
            return nil
        }
        sqlite3_busy_timeout(opened, 500)
        return (opened, tmp)
    }

    private static func prepare(_ db: OpaquePointer, _ sql: String) -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        return stmt
    }

    private static func querySingleInt64(_ db: OpaquePointer, _ sql: String) -> Int64? {
        guard let stmt = prepare(db, sql) else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private static func columnText(_ stmt: OpaquePointer?, _ col: Int32) -> String? {
        guard let c = sqlite3_column_text(stmt, col) else { return nil }
        return String(cString: c)
    }

    private static func columnData(_ stmt: OpaquePointer?, _ col: Int32) -> Data? {
        let count = sqlite3_column_bytes(stmt, col)
        guard count > 0, let ptr = sqlite3_column_blob(stmt, col) else { return nil }
        return Data(bytes: ptr, count: Int(count))
    }
}
