import Foundation

/// Runs the bundled Go `cast-receiver` (Google Cast v2 receiver, from the Macast arm64 build)
/// and points it at our local HTTP server so Cast media actions arrive as JSON on /cast-forward.
final class CastService {
    private var proc: Process?
    private(set) var port: UInt16 = 0

    static func resolveBinary() -> String? {
        // 插件化后：cast-receiver 按需下载安装到 Application Support/Plugins/cast-receiver/
        let plugin = PluginStore.shared.castReceiverBinaryURL.path
        if FileManager.default.isExecutableFile(atPath: plugin) { return plugin }
        // 兼容旧包里内置的 bin/cast-receiver（如仍存在）
        if let res = Bundle.main.resourceURL?.appendingPathComponent("bin/cast-receiver").path,
           FileManager.default.isExecutableFile(atPath: res) {
            return res
        }
        return nil
    }

    static func portIsFree(_ port: UInt16) -> Bool {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        defer { close(s) }
        var yes: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("0.0.0.0")
        let rc = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(s, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return rc == 0
    }

    /// Kill orphaned `cast-receiver` processes left behind by a killed/crashed previous run
    /// (PPID == 1). They keep TCP 8009..8020 + mDNS UDP 5353 bound and show up as duplicate
    /// cast targets, so sweep them before starting a fresh one.
    private static let reapQueue = DispatchQueue(label: "eavesparrow.reap.castreceiver")
    private static let orphanPattern = "Resources/bin/cast-receiver|Plugins/cast-receiver/cast-receiver"

    static func reapStaleReceivers() {
        reapQueue.sync {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            task.arguments = ["-P", "1", "-f", orphanPattern]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { return }
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard let out = String(data: data, encoding: .utf8) else { return }
            for line in out.split(whereSeparator: { $0.isNewline }) {
                guard let pid = pid_t(line.trimmingCharacters(in: .whitespaces)), pid > 1 else { continue }
                if kill(pid, SIGKILL) == 0 {
                    Log.shared.info("cast-receiver: reaped stale orphan pid=\(pid)")
                }
            }
        }
    }

    private var logHandle: FileHandle?

    /// Launch cast-receiver: TLS on 8009..8020, media actions forwarded to `forwardURL`.
    func start(name: String, id: String, forwardURL: String) {
        Self.reapStaleReceivers()
        stop()
        guard let bin = Self.resolveBinary() else {
            Log.shared.error("cast-receiver binary not found in bundle (Resources/bin/cast-receiver)")
            return
        }
        var chosen: UInt16 = 0
        for p in UInt16(8009)...UInt16(8020) where Self.portIsFree(p) {
            chosen = p
            break
        }
        guard chosen != 0 else {
            Log.shared.error("cast-receiver: no free port in 8009-8020")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        // cast-receiver writes cert.pem into its cwd → must be a writable directory
        let workDir = NSHomeDirectory() + "/Library/Application Support/EavesSparrow/Cast"
        p.currentDirectoryURL = URL(fileURLWithPath: workDir)
        p.arguments = [
            "-name", name,
            "-id", id,
            "-port", String(chosen),
            "-forward-url", forwardURL,
            "-dashboard", "0",
        ]
        // cast-receiver's stderr/stdout goes to ~/Library/Logs/cast-receiver.log for diagnosis
        let logPath = NSHomeDirectory() + "/Library/Logs/cast-receiver.log"
        FileManager.default.createFile(atPath: logPath, contents: nil)
        if let fh = FileHandle(forWritingAtPath: logPath) {
            p.standardOutput = fh
            p.standardError = fh
            logHandle = fh
        } else {
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
        }
        p.terminationHandler = { [weak self] proc in
            Log.shared.info("cast-receiver exited status=\(proc.terminationStatus)")
            DispatchQueue.main.async {
                if self?.proc === proc { self?.proc = nil; self?.port = 0 }
                self?.closeLogHandle()
            }
        }
        do {
            try p.run()
        } catch {
            Log.shared.error("cast-receiver launch failed: \(error)")
            return
        }
        proc = p
        port = chosen
        Log.shared.info("cast-receiver started pid=\(p.processIdentifier) port=\(chosen) forward=\(forwardURL)")
    }

    func stop() {
        if let p = proc {
            if p.isRunning { p.terminate() }
            proc = nil
        }
        port = 0
        closeLogHandle()
    }

    private func closeLogHandle() {
        try? logHandle?.close()
        logHandle = nil
    }
}
