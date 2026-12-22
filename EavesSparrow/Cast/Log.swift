import Foundation

final class Log {
    static let shared = Log()
    private let lock = NSLock()
    private let fmt: DateFormatter
    private var fh: FileHandle?
    let logPath: String

    private init() {
        fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss.SSS"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        logPath = dir.appendingPathComponent("EavesSparrowCast.log").path
        // 超过 5MB 先归档成 .old（只保留一份），避免日志无限增长
        if let attrs = try? FileManager.default.attributesOfItem(atPath: logPath),
           let size = attrs[.size] as? Int64, size > 5 * 1024 * 1024 {
            let old = logPath + ".old"
            try? FileManager.default.removeItem(atPath: old)
            try? FileManager.default.moveItem(atPath: logPath, toPath: old)
        }
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil)
        }
        fh = FileHandle(forWritingAtPath: logPath)
        fh?.seekToEndOfFile()   // 追加而不是从偏移 0 覆盖（旧日志尾部会残留）
    }

    func info(_ s: String) { write("INFO", s) }
    func error(_ s: String) { write("ERR ", s) }

    private func write(_ level: String, _ s: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "[\(fmt.string(from: Date()))] \(level) \(s)\n"
        guard let d = line.data(using: .utf8) else { return }
        try? FileHandle.standardOutput.write(contentsOf: d)
        try? fh?.write(contentsOf: d)
    }
}
