//
//  MessagesMonitor.swift
//  eavesparrow
//
//  短信监听源：FSEvents 盯 ~/Library/Messages → 直读 chat.db（SQLite3 C API）。
//  - ROWID 水位：只取 ROWID > 水位的消息，每次最多 50 条。
//  - 水位守卫（改造版经验）：启动时对齐到 MAX(ROWID)；读不到（无 FDA）则
//    首轮文件事件只补建水位、不回扫历史 —— 避免权限恢复/重启时旧验证码风暴。
//  - text 为空时从 attributedBody 恢复正文。
//

import Foundation
import SQLite3

final class MessagesMonitor {
    struct Message: Equatable {
        let rowid: Int64
        let body: String
        let handle: String?
    }

    static let maxNewMessages = 50
    static let defaultDBPath = NSHomeDirectory() + "/Library/Messages/chat.db"
    static let defaultWatchDir = NSHomeDirectory() + "/Library/Messages"

    let dbPath: String
    let watchDir: String

    private let queue = DispatchQueue(label: "messauto.messages")
    private var lastRowID: Int64 = 0
    private var watermarkReady = false
    private var watcher: FileEventWatcher?
    private var pollTimer: DispatchSourceTimer?
    private var lastDBStamp: String?

    /// 有新消息（已恢复正文的非空消息）时回调，在内部队列上调用。
    var onMessages: (([Message]) -> Void)?
    /// 诊断日志回调（可选）。
    var onLog: ((String) -> Void)?

    init(dbPath: String = MessagesMonitor.defaultDBPath,
         watchDir: String = MessagesMonitor.defaultWatchDir) {
        self.dbPath = dbPath
        self.watchDir = watchDir
    }

    deinit {
        pollTimer?.cancel()
        watcher?.stop()
    }

    var isWatermarkReady: Bool { queue.sync { watermarkReady } }
    var watermark: Int64 { queue.sync { lastRowID } }

    // MARK: - 启停

    /// 开始监听：先对齐水位，再挂 FSEvents（chat.db / chat.db-wal / chat.db-shm）。
    @discardableResult
    func start() -> Bool {
        guard watcher == nil else { return true }
        // 水位对齐放在自己的串行队列（不在调用方线程上读 SQLite，避免阻塞主线程）
        queue.async { [weak self] in
            guard let self, !self.watermarkReady else { return }
            if self._establishWatermark() {
                self.onLog?("水位对齐 ROWID=\(self.lastRowID)")
            } else {
                self.onLog?("消息库暂不可读（无完全磁盘访问？）——首轮只建水位，不回扫")
            }
        }
        let w = FileEventWatcher(paths: [watchDir]) { [weak self] paths in
            guard let self else { return }
            let names = paths.map { ($0 as NSString).lastPathComponent }
            if ProcessInfo.processInfo.environment["MESS_AUTO_DEBUG"] != nil {
                self.onLog?("消息库 FSEvent raw: \(names.joined(separator: ","))")
            }
            let hit = names.contains { $0 == "chat.db" || $0 == "chat.db-wal" || $0 == "chat.db-shm" }
            guard hit else { return }
            self.queue.async { [weak self] in
                guard let self else { return }
                let messages = self._poll()
                if !messages.isEmpty { self.onMessages?(messages) }
            }
        }
        watcher = w
        let ok = w.start()
        if !ok { watcher = nil }
        // 轮询兜底（1s）：真机短信测试发现 ~/Library/Messages 的 FSEvents 对 imagent 的
        // chat.db-wal 写入收不到事件 → 用 chat.db/-wal/-shm 的 size+mtime 签名变化触发 _poll
        //（空闲时只 stat 三个文件，不查库）。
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

    /// chat.db / -wal / -shm 的 size+mtime 签名；变了才查库。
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

    private func pollTick() {
        let stamp = dbStamp()
        if stamp == lastDBStamp { return }
        lastDBStamp = stamp
        let messages = _poll()
        if !messages.isEmpty { onMessages?(messages) }
    }

    // MARK: - 水位

    /// 把水位对齐到当前 MAX(ROWID)。成功返回 true（空表 → 0 也算成功）。
    @discardableResult
    func establishWatermark() -> Bool {
        queue.sync { _establishWatermark() }
    }

    private func _establishWatermark() -> Bool {
        guard let db = openDB() else { return false }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(ROWID), 0) FROM message;", -1, &stmt, nil) == SQLITE_OK else {
            return false
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return false }
        lastRowID = sqlite3_column_int64(stmt, 0)
        watermarkReady = true
        return true
    }

    // MARK: - 读取

    /// 拉一批新消息（ROWID > 水位，最多 50 条），并推进水位。
    /// 水位未就绪时只补建水位、返回空（不回扫）。
    @discardableResult
    func poll() -> [Message] {
        queue.sync { _poll() }
    }

    private func _poll() -> [Message] {
        if !watermarkReady {
            if _establishWatermark() {
                onLog?("水位补建成功 ROWID=\(lastRowID)，跳过本轮历史消息")
            }
            return []
        }
        guard let db = openDB() else { return [] }
        defer { sqlite3_close(db) }

        let sql = """
            SELECT m.ROWID, COALESCE(m.text, ''), m.attributedBody, COALESCE(h.id, '')
            FROM message m LEFT JOIN handle h ON m.handle_id = h.ROWID
            WHERE m.ROWID > ? ORDER BY m.ROWID ASC LIMIT ?;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, lastRowID)
        sqlite3_bind_int(stmt, 2, Int32(Self.maxNewMessages))

        var messages: [Message] = []
        var maxRowID = lastRowID
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowid = sqlite3_column_int64(stmt, 0)
            if rowid > maxRowID { maxRowID = rowid }

            var body = columnText(stmt, 1) ?? ""
            if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let blob = columnData(stmt, 2),
               let recovered = AttributedBodyParser.extractText(from: blob) {
                body = recovered
            }
            let handle = columnText(stmt, 3)
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append(Message(rowid: rowid,
                                        body: body,
                                        handle: (handle?.isEmpty ?? true) ? nil : handle))
            }
        }
        if maxRowID > lastRowID { lastRowID = maxRowID }
        return messages
    }

    // MARK: - 自检探针（FDA 生效与否）

    /// chat.db 是否可读（= 完全磁盘访问是否生效）。
    static func isReadable(dbPath: String = defaultDBPath) -> Bool {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return false
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let ok = sqlite3_prepare_v2(db, "SELECT 1 FROM message LIMIT 1;", -1, &stmt, nil) == SQLITE_OK
        if stmt != nil { sqlite3_finalize(stmt) }
        return ok
    }

    // MARK: - SQLite 辅助

    private func openDB() -> OpaquePointer? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(db, 500)
        return db
    }

    private func columnText(_ stmt: OpaquePointer?, _ col: Int32) -> String? {
        guard let c = sqlite3_column_text(stmt, col) else { return nil }
        return String(cString: c)
    }

    private func columnData(_ stmt: OpaquePointer?, _ col: Int32) -> Data? {
        let count = sqlite3_column_bytes(stmt, col)
        guard count > 0, let ptr = sqlite3_column_blob(stmt, col) else { return nil }
        return Data(bytes: ptr, count: Int(count))
    }
}
