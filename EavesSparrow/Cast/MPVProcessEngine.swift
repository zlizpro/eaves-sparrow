import Foundation
import AppKit
import Darwin

enum MPVEngineBackend: Sendable {
    case mpv    // external mpv binary + IPC socket
    case iina   // IINA (iina-cli launches IINA with --mpv-input-ipc-server, same IPC protocol)
}

/// mpv(-family) child process + JSON IPC over a Unix domain socket.
/// Commands use the mpv >= 0.40 `loadfile <url> replace -1 {start:...}` signature.
final class MPVProcessEngine: PlaybackEngine {
    var onEvent: ((PlaybackEvent) -> Void)?

    let backend: MPVEngineBackend   // internal: AppModel checks whether window prefs apply (mpv only)
    private let ontop: Bool
    private let hwdecEnabled: Bool
    private let configuredPath: String?
    private let queue = DispatchQueue(label: "MacastNext.mpv")

    private var proc: Process?
    private var sockPath = ""
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var buffer = Data()
    private var running = false
    private var pendingVolume: Int?
    private var pendingLoad: (url: String, start: String, fields: String?)?
    private var idleTimer: DispatchSourceTimer?
    private var mpvIsIdle = false
    private var intentionalExit = false

    /// Seconds an idle mpv child stays around after playback ends before it exits (the next
    /// cast relaunches it). Overridable with env MACASTSWIFT_MPV_IDLE_EXIT (tests only).
    private var idleShutdownDelay: TimeInterval {
        if let s = ProcessInfo.processInfo.environment["MACASTSWIFT_MPV_IDLE_EXIT"], let v = Double(s), v > 0 {
            return v
        }
        return 90
    }

    init(backend: MPVEngineBackend = .mpv, ontop: Bool = true, hwdecEnabled: Bool = true, mpvPath: String? = nil) {
        self.backend = backend
        self.ontop = ontop
        self.hwdecEnabled = hwdecEnabled
        self.configuredPath = mpvPath
    }

    private var label: String { backend == .iina ? "iina" : "mpv" }

    // MARK: - path resolution

    /// Kill mpv helpers orphaned by an earlier instance that died without cleanup (crash / SIGKILL):
    /// they run with `--idle=yes`, so their window stays on screen on top of everything.
    static func reapStaleOrphans() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-P", "1", "-f", "macastnext-mpv-"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return }
        task.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let out = String(data: data, encoding: .utf8) else { return }
        for line in out.split(whereSeparator: { $0.isNewline }) {
            guard let pid = pid_t(line.trimmingCharacters(in: .whitespaces)), pid > 1 else { continue }
            if kill(pid, SIGTERM) == 0 {
                Log.shared.info("mpv: reaped stale orphan pid=\(pid)")
            }
        }
    }

    static func resolveMPVPath(configured: String? = nil) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates: [String] = []
        if let c = configured, !c.isEmpty { candidates.append((c as NSString).expandingTildeInPath) }
        if let res = Bundle.main.resourceURL?.appendingPathComponent("mpv.app/Contents/MacOS/mpv").path {
            candidates.append(res)
        }
        candidates += [
            "\(home)/Applications/mpv.app/Contents/MacOS/mpv",
            "/Applications/mpv.app/Contents/MacOS/mpv",
            "/Applications/Macast.app/Contents/Resources/mpv.app/Contents/MacOS/mpv",
            "/opt/homebrew/bin/mpv",          // Homebrew (Apple Silicon)
            "/usr/local/bin/mpv",             // Homebrew (Intel)
            "/opt/local/bin/mpv",             // MacPorts
            "\(home)/bin/mpv",
            "\(home)/.local/bin/mpv",
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) { return c }
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for d in path.split(separator: ":") {
                let cand = "\(d)/mpv"
                if FileManager.default.isExecutableFile(atPath: cand) { return cand }
            }
        }
        return nil
    }

    static func resolveIINAPath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates: [String] = []
        // LaunchServices 查找：IINA 装在任意目录 / 改了名也能找到
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.colliderli.iina") {
            candidates.append(app.appendingPathComponent("Contents/MacOS/iina-cli").path)
        }
        candidates += [
            "/Applications/IINA.app/Contents/MacOS/iina-cli",
            "\(home)/Applications/IINA.app/Contents/MacOS/iina-cli",
            "/opt/homebrew/bin/iina-cli",
            "/usr/local/bin/iina-cli",
            "\(home)/bin/iina-cli",
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for d in path.split(separator: ":") { candidates.append("\(d)/iina-cli") }
        }
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) { return c }
        return nil
    }

    // MARK: - lifecycle

    func start() {
        queue.async { [weak self] in self?.startOnQueue() }
    }

    /// Logical start only — neither backend spawns a process here. mpv is spawned on the first
    /// load() and exits again after an idle timeout, so nothing runs while nothing is playing.
    private func startOnQueue() {
        guard !running else { return }
        running = true
        if backend == .iina {
            // IINA is launched lazily by load(): iina-cli needs the media URL on the command
            // line (--mpv-start / --mpv-http-header-fields must be launch-time mpv options).
            Log.shared.info("iina backend ready (launched on first load)")
            return
        }
        Log.shared.info("mpv backend ready (launched on first load)")
    }

    /// Spawn the external mpv child (called from load() when no process is running).
    private func spawnMPVOnQueue() {
        guard running, proc == nil else { return }
        intentionalExit = false
        guard let mpv = Self.resolveMPVPath(configured: configuredPath) else {
            Log.shared.error("mpv binary not found")
            onEvent?(.error("找不到 mpv 可执行文件"))
            running = false
            return
        }
        sockPath = NSTemporaryDirectory() + "macastnext-mpv-\(getpid()).sock"
        unlink(sockPath)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: mpv)
        // Window settings map to mpv's launch options exactly like Macast's MPVRenderer:
        //   position → --geometry=<x>%:<y>%   (LeftTop 2,5 · LeftBottom 2,98 · RightTop 98,5 ·
        //   RightBottom 98,98 · Center 50,50)
        //   size     → --autofit 15/20/35% (small/normal/large) · auto → --autofit-larger=90% ·
        //   fullscreen → --fullscreen
        let st = SettingsStore.shared.settings
        let posMap: [String: (Int, Int)] = ["topLeft": (2, 5), "bottomLeft": (2, 98), "topRight": (98, 5),
                                            "bottomRight": (98, 98), "center": (50, 50)]
        let pos = posMap[st.playerWindowPosition] ?? (50, 50)
        var args = [
            "--input-ipc-server=\(sockPath)",
            "--idle=yes",
            "--no-terminal",
            "--image-display-duration=inf",
            "--audio-display=no",    // audio-only items: no mpv cover-art window — AudioWindow is the UI
            "--save-position-on-quit=yes",
            "--geometry=\(pos.0)%:\(pos.1)%",
            "--on-all-workspaces",
            "--macos-app-activation-policy=accessory",
            "--title=\(AppIdentity.name)",
        ]
        // Same boxes as the embedded window (640×360 / 960×540 / 1280×720, auto → 90%).
        // mpv --autofit on macOS is evaluated in BACKING PIXELS, not points (实测 mpv 0.42 / 27.3：
        // 2x Retina 屏上 --autofit=1361x854 只给出 240×427 pt 的窗口 = 目标的一半；必须 ×backingScaleFactor)。
        // Clamp every box to 90% of the screen's visible frame so a window can never overflow.
        let screen = NSScreen.main ?? NSScreen.screens.first
        let hdpi = screen?.backingScaleFactor ?? 2
        let vf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let capW = Int((vf.width * 0.9 * hdpi).rounded())
        let capH = Int((vf.height * 0.9 * hdpi).rounded())
        switch st.playerWindowSize {
        case "small": args.append("--autofit=\(min(Int((640 * hdpi).rounded()), capW))x\(min(Int((360 * hdpi).rounded()), capH))")
        case "large": args.append("--autofit=\(min(Int((1280 * hdpi).rounded()), capW))x\(min(Int((720 * hdpi).rounded()), capH))")
        case "auto":
            // 自动 = fit the video into 90% of the screen's visible frame, keeping aspect ratio:
            // scales small videos UP and big videos DOWN (mpv --autofit always fills the box).
            args.append("--autofit=\(capW)x\(capH)")
        case "fullscreen": args.append("--fullscreen")
        default: args.append("--autofit=\(min(Int((960 * hdpi).rounded()), capW))x\(min(Int((540 * hdpi).rounded()), capH))")
        }
        if hwdecEnabled { args.append("--hwdec=auto") }
        if st.forceDedicatedGPU { args.append("--macos-force-dedicated-gpu=yes") }
        if ontop {
            args.append("--ontop")
            args.append("--ontop-level=system")
        }
        // user mpv Lua scripts (Macast passed <base>/scripts/*.lua as --script=…)
        for path in UserScripts.luaFiles() {
            args.append("--script=\(path)")
        }
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            Log.shared.error("mpv launch failed: \(error)")
            onEvent?(.error("mpv 启动失败: \(error.localizedDescription)"))
            running = false
            return
        }
        attachTerminationHandler(p)
        proc = p
        mpvIsIdle = false
        Log.shared.info("mpv started pid=\(p.processIdentifier) bin=\(mpv)")
        connectLoop(attempt: 0)
    }

    private func attachTerminationHandler(_ p: Process) {
        p.terminationHandler = { [weak self] proc in
            let status = proc.terminationStatus
            self?.queue.async { [weak self] in
                guard let self = self else { return }
                Log.shared.info("\(self.label) process exited status=\(status)")
                self.connectionLostIfNeeded()
                self.proc = nil
                self.mpvIsIdle = false
                self.cancelIdleShutdownOnQueue(log: false)
                let wasIntentional = self.intentionalExit
                self.intentionalExit = false
                guard self.running else { return }
                if wasIntentional {
                    // our own idle-timeout exit — state already reported as stopped/idle
                    Log.shared.info("\(self.label) idle exit complete (will relaunch on next cast)")
                    return
                }
                // Window closed by the user / process died: report idle (DLNA → STOPPED).
                // No auto-respawn — the next load() spawns a fresh process.
                self.onEvent?(.idle)
            }
        }
    }

    /// Launch IINA for the given URL: iina-cli passes the URL, --mpv-start and
    /// --mpv-http-header-fields to its embedded mpv and opens the JSON IPC socket.
    private func launchIINA(url: String, start: String, fields: String?) {
        guard running else { return }
        guard let cli = Self.resolveIINAPath() else {
            Log.shared.error("iina-cli not found")
            onEvent?(.error("找不到 iina-cli（请先安装 IINA）"))
            return
        }
        sockPath = NSTemporaryDirectory() + "macastnext-iina-\(getpid()).sock"
        unlink(sockPath)
        connectionLostIfNeeded()
        if let p = proc, p.isRunning { p.terminate() }
        proc = nil

        let p = Process()
        p.executableURL = URL(fileURLWithPath: cli)
        var args = [
            // --no-stdin is REQUIRED: without it iina-cli (when stdin is not a tty, e.g. spawned
            // by our app) switches to stdin-piping mode and silently ignores the URL argument.
            "--no-stdin",
            "--keep-running",
            "--mpv-input-ipc-server=\(sockPath)",
            "--mpv-start=\(start)",
        ]
        if let f = fields { args.append("--mpv-http-header-fields=\(f)") }
        args.append(url)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        attachTerminationHandler(p)
        do {
            try p.run()
        } catch {
            Log.shared.error("iina launch failed: \(error)")
            onEvent?(.error("IINA 启动失败: \(error.localizedDescription)"))
            return
        }
        proc = p
        Log.shared.info("iina started pid=\(p.processIdentifier) url=\(url) start=\(start) headers=\(fields == nil ? "none" : fields!.count > 80 ? String(fields!.prefix(80)) + "…" : fields!)")
        connectLoop(attempt: 0)
    }

    private func connectLoop(attempt: Int) {
        guard running, fd < 0 else { return }
        guard attempt < 60 else {
            Log.shared.error("\(label) IPC connect failed after \(attempt) attempts")
            return
        }
        if let p = proc, !p.isRunning {
            Log.shared.error("\(label) exited before IPC connect")
            return
        }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        if s >= 0 {
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(sockPath.utf8CString)
            withUnsafeMutableBytes(of: &addr.sun_path) { dst in
                let n = min(dst.count, bytes.count)
                for i in 0..<n { dst[i] = UInt8(bitPattern: bytes[i]) }
            }
            let r = withUnsafePointer(to: &addr) { ptr -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    connect(s, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if r == 0 {
                fd = s
                let flags = fcntl(s, F_GETFL, 0)
                _ = fcntl(s, F_SETFL, flags | O_NONBLOCK)
                setupReadSource()
                observeProperties()
                if let v = pendingVolume { sendNow(["set_property", "volume", v]) }
                cancelIdleShutdownOnQueue()
                if let pl = pendingLoad {
                    pendingLoad = nil
                    sendLoadNow(url: pl.url, start: pl.start, fields: pl.fields)
                    Log.shared.info("\(label) deferred loadfile sent \(pl.url) start=\(pl.start)")
                }
                Log.shared.info("\(label) IPC connected")
                return
            }
            close(s)
        }
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.connectLoop(attempt: attempt + 1)
        }
    }

    func shutdown() {
        // 强持有 self 到 shutdown 执行完，避免调用方立即弃引用时 mpv 子进程成孤儿
        queue.async { self.shutdownOnQueue() }
    }

    /// Synchronous teardown for signal handlers / app termination (main thread).
    func shutdownSync() {
        queue.sync { self.shutdownOnQueue() }
    }

    private func shutdownOnQueue() {
        guard running || fd >= 0 || proc != nil else { return }
        running = false
        pendingLoad = nil
        idleTimer?.cancel()
        idleTimer = nil
        mpvIsIdle = false
        intentionalExit = false
        sendNow(["quit"])
        readSource?.cancel()
        readSource = nil
        buffer.removeAll()
        if let p = proc, p.isRunning { p.terminate() }
        proc = nil
        Log.shared.info("\(label) shutdown")
    }

    // MARK: - idle exit (lazy mpv lifecycle)

    private func scheduleIdleShutdownOnQueue() {
        guard backend == .mpv, proc != nil else { return }
        idleTimer?.cancel()
        let delay = idleShutdownDelay
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + delay)
        t.setEventHandler { [weak self] in self?.idleShutdownOnQueue() }
        t.resume()
        idleTimer = t
        Log.shared.info("mpv idle → auto-exit scheduled in \(Int(delay))s")
    }

    private func cancelIdleShutdownOnQueue(log: Bool = true) {
        guard idleTimer != nil else { return }
        idleTimer?.cancel()
        idleTimer = nil
        if log { Log.shared.info("mpv idle-exit cancelled (new load)") }
    }

    private func idleShutdownOnQueue() {
        idleTimer?.cancel()
        idleTimer = nil
        guard proc != nil, mpvIsIdle else { return }
        Log.shared.info("mpv idle for \(Int(idleShutdownDelay))s → exiting to free memory (relaunches on next cast)")
        intentionalExit = true
        sendNow(["quit"])
        let target = proc
        queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, let p = target, p === self.proc, p.isRunning else { return }
            Log.shared.info("mpv did not exit after quit — terminating")
            p.terminate()
        }
    }

    // MARK: - commands

    func load(url: String, start: String, title: String?) {
        _ = title   // external mpv window title stays "MacastNext"; title is used by the embedded engine
        let s = start.isEmpty ? "0" : start
        let parsed = URLHeaderParser.parse(url)
        Log.shared.info("\(label) load requested \(url) start=\(s)")
        queue.async { [weak self] in
            guard let self = self else { return }
            self.cancelIdleShutdownOnQueue()
            if self.fd >= 0 {
                self.sendLoadNow(url: parsed.url, start: s, fields: parsed.httpHeaderFields)
                return
            }
            if self.backend == .iina {
                if self.proc == nil && self.running {
                    // no IINA running yet → launch it with this media
                    self.launchIINA(url: parsed.url, start: s, fields: parsed.httpHeaderFields)
                } else {
                    self.pendingLoad = (url: parsed.url, start: s, fields: parsed.httpHeaderFields)
                }
                return
            }
            // mpv: lazy-spawn the child if needed, deliver the load once IPC is back
            self.pendingLoad = (url: parsed.url, start: s, fields: parsed.httpHeaderFields)
            if self.proc == nil { self.spawnMPVOnQueue() }
        }
    }

    private func sendLoadNow(url: String, start s: String, fields: String?) {
        if let f = fields {
            sendNow(["set_property", "http-header-fields", f])
        }
        sendNow(["set_property", "pause", false])
        sendNow(["loadfile", url, "replace", -1, ["start": s]])
        Log.shared.info("\(label) loadfile sent fd=\(fd) \(url) start=\(s) headers=\(fields == nil ? "no" : "yes")")
    }

    func play() { send(["set_property", "pause", false]) }
    func pause() { send(["set_property", "pause", true]) }
    func stopPlayback() { send(["stop"]) }
    func seek(to target: String) { send(["seek", target, "absolute"]) }

    func setVolume(_ v: Int) {
        queue.async { [weak self] in
            self?.pendingVolume = v
            self?.sendNow(["set_property", "volume", v])
        }
    }

    func setMute(_ m: Bool) { send(["set_property", "mute", m]) }

    // NVA extras
    func setSpeed(_ speed: Double) { send(["set_property", "speed", speed]) }
    func setSubtitleFile(_ path: String) { send(["sub-add", path, "select"]) }
    func setSubtitleVisibility(_ visible: Bool) { send(["set_property", "sub-visibility", visible]) }
    func showText(_ text: String, durationMs: Int) { send(["show-text", text, durationMs]) }
    func setTitle(_ title: String) { send(["set_property", "force-media-title", title]) }

    private func send(_ command: [Any]) {
        queue.async { [weak self] in self?.sendNow(command) }
    }

    private func sendNow(_ command: [Any]) {
        guard fd >= 0 else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: ["command": command]) else { return }
        Log.shared.info("mpv send fd=\(fd): \(String(data: data, encoding: .utf8) ?? "")")
        var line = data
        line.append(0x0A)
        line.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = write(fd, base.advanced(by: written), raw.count - written)
                if n <= 0 { break }
                written += n
            }
        }
    }

    private func observeProperties() {
        let props: [(Int, String)] = [
            (1, "volume"), (2, "time-pos"), (3, "pause"), (4, "mute"),
            (5, "duration"), (6, "track-list"), (7, "speed"),
        ]
        for (id, name) in props { sendNow(["observe_property", id, name]) }
    }

    // MARK: - reading

    private func setupReadSource() {
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.readAvailable() }
        src.setCancelHandler { [weak self] in
            guard let self = self else { return }
            if self.fd >= 0 {
                close(self.fd)
                self.fd = -1
            }
        }
        src.resume()
        readSource = src
    }

    private func readAvailable() {
        var buf = [UInt8](repeating: 0, count: 65536)
        var reachedEOF = false
        while fd >= 0 {
            let n = read(fd, &buf, buf.count)
            if n > 0 {
                buffer.append(buf, count: n)
            } else if n < 0 && errno == EINTR {
                continue
            } else if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                break
            } else {
                // n == 0 (peer closed) or a fatal read error
                reachedEOF = true
                break
            }
        }
        while let idx = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<idx)
            buffer.removeSubrange(buffer.startIndex...idx)
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                handleMessage(obj)
            }
        }
        if reachedEOF { connectionLostIfNeeded() }
    }

    /// mpv closed its IPC socket. MUST cancel the read source: a dispatch read source on an
    /// EOF fd keeps firing forever, pinning a CPU core at 100% and blocking the mpv queue.
    private func connectionLostIfNeeded() {
        guard readSource != nil else { return }
        Log.shared.info("\(label) IPC closed (EOF)")
        readSource?.cancel()   // cancel handler closes fd and sets fd = -1
        readSource = nil
        buffer.removeAll()
    }

    private func handleMessage(_ msg: [String: Any]) {
        if let err = msg["error"] as? String, err != "success" {
            Log.shared.error("mpv error reply: \(msg)")
            return
        }
        guard let event = msg["event"] as? String else { return }
        switch event {
        case "property-change":
            let id = msg["id"] as? Int ?? -1
            let data = msg["data"]
            switch id {
            case 1:
                if let v = data as? Double { onEvent?(.volumeChanged(v)) }
                else if let v = data as? Int { onEvent?(.volumeChanged(Double(v))) }
            case 2:
                if let v = data as? Double { onEvent?(.timePos(v)) }
            case 3:
                if let v = data as? Bool { onEvent?(.pauseChanged(v)) }
            case 4:
                if let v = data as? Bool { onEvent?(.muteChanged(v)) }
            case 5:
                if let v = data as? Double { onEvent?(.duration(v)) }
            case 6:
                if let arr = data as? [[String: Any]] { onEvent?(.trackCount(arr.count)) }
            case 7:
                if let v = data as? Double { onEvent?(.speedChanged(v)) }
            default:
                break
            }
        case "end-file":
            scheduleIdleShutdownOnQueue()
            let reason = msg["reason"] as? String ?? ""
            switch reason {
            case "eof": onEvent?(.eof)
            case "error": onEvent?(.error(msg["file_error"] as? String ?? "playback error"))
            default: onEvent?(.ended(reason: reason))
            }
        case "start-file":
            mpvIsIdle = false
            cancelIdleShutdownOnQueue()
            onEvent?(.fileLoaded)
        case "playback-restart":
            mpvIsIdle = false
            cancelIdleShutdownOnQueue()
            onEvent?(.playbackRestart)
        case "idle":
            mpvIsIdle = true
            onEvent?(.idle)
            scheduleIdleShutdownOnQueue()
        default:
            break
        }
    }
}
