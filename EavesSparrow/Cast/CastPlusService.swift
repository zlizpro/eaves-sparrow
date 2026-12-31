import Foundation
import AppKit
import Combine
import Darwin

struct CastPlusProfile: Identifiable, Hashable {
    let id: String
    let titleZh: String
    let titleEn: String
    let width: Int
    let height: Int
    let fps: Int
    let bitrate: Int
    var title: String { L.t(titleZh, titleEn) }

    static let all: [CastPlusProfile] = [
        .init(id: "1080p60", titleZh: "视频 1080p · 60fps", titleEn: "Video 1080p · 60fps",
              width: 1920, height: 1080, fps: 60, bitrate: 7_500_000),
        .init(id: "1080p30", titleZh: "高清 1080p · 30fps", titleEn: "HD 1080p · 30fps",
              width: 1920, height: 1080, fps: 30, bitrate: 8_000_000),
        .init(id: "720p60", titleZh: "流畅 720p · 60fps", titleEn: "Smooth 720p · 60fps",
              width: 1280, height: 720, fps: 60, bitrate: 5_500_000),
        .init(id: "1440p60", titleZh: "超清 1440p · 60fps", titleEn: "Ultra 1440p · 60fps",
              width: 2560, height: 1440, fps: 60, bitrate: 16_000_000),
        .init(id: "4k60", titleZh: "4K · 60fps", titleEn: "4K · 60fps",
              width: 3840, height: 2160, fps: 60, bitrate: 20_000_000),
        .init(id: "16x10", titleZh: "镜像 16:10 · 60fps", titleEn: "Mirror 16:10 · 60fps",
              width: 1280, height: 800, fps: 60, bitrate: 5_500_000),
    ]

    static func find(_ id: String) -> CastPlusProfile {
        all.first { $0.id == id } ?? all[0]
    }
}

/// Cast+（华为鸿蒙无线投屏）接收服务：拉起插件二进制 eaves-castplus，走 CastPlus 原生通道
/// （socketpair 视频/音频帧 + `native` JSON 反控），宿主内 NativeChannel/NativeWindow 负责低延迟渲染与反控。
@MainActor
final class CastPlusService: ObservableObject {
    static let shared = CastPlusService()

    @Published var status: String = L.t("未启动", "Stopped")
    @Published var pin: String?
    @Published var pairingIP: String?
    @Published var isRunning = false
    @Published var isPlaying = false
    @Published var lastError: String?
    @Published var statsText: String = ""
    @Published var bindingText: String = L.t("未绑定（首次需输配对码）", "Not bound (first pairing needs PIN)")
    @Published var endpointText: String = ""

    private var process: Process?
    private var channel: NativeChannel?
    private var outputBuffer = Data()
    private var errorBuffer = Data()
    private var activeToken = UUID()
    private let pairWindow = CastPlusPairWindow()

    private init() {}

    var binaryURL: URL { PluginStore.shared.castplusBinaryURL }

    func startIfNeeded() {
        guard AppModel.shared.settings.castPlusEnabled else { return }
        guard PluginStore.shared.isInstalled(.castplus) else {
            lastError = L.t("Cast+ 插件未安装", "Cast+ plugin is not installed")
            status = lastError!
            return
        }
        if !isRunning { start() }
    }

    private func castDir() -> URL {
        let dir = PluginStore.shared.rootDir.deletingLastPathComponent().appendingPathComponent("Cast", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func deviceID() -> String {
        let url = castDir().appendingPathComponent("castplus-device-id.txt")
        if let s = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           s.count == 64, s.allSatisfy({ $0.isHexDigit }) {
            return s.lowercased()
        }
        var hex = ""
        while hex.count < 64 {
            hex += UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        }
        let id = String(hex.prefix(64))
        try? id.write(to: url, atomically: true, encoding: .utf8)
        return id
    }

    private func displayName() -> String {
        let raw = AppModel.shared.settings.friendlyName.trimmingCharacters(in: .whitespacesAndNewlines)
        var out = ""
        for ch in raw {
            if ch.isNewline || ch.unicodeScalars.contains(where: { $0.value < 0x20 }) { continue }
            if out.utf8.count + String(ch).utf8.count > 63 { break }
            out.append(ch)
        }
        return out.isEmpty ? "檐雀" : out
    }

    private func pickNetwork() -> (ip: String, prefix: Int)? {
        let ifs = getIPv4Interfaces()
        guard let n = ifs.first(where: { $0.name == "en0" })
            ?? ifs.first(where: { $0.name == "en1" })
            ?? ifs.first else { return nil }
        let bits = ipv4ToHostOrder(n.netmask).nonzeroBitCount
        guard (1...30).contains(bits) else { return nil }
        return (n.ip, bits)
    }

    private func bindCheckTcpReuse(_ type: Int32, _ port: UInt16) -> Bool {
        let fd = socket(AF_INET, type, 0)
        guard fd >= 0 else { return true }
        defer { close(fd) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: 0)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return rc == 0
    }

    private func reapStaleHelpers() {
        let path = binaryURL.path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        p.arguments = ["-f", path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        if p.terminationStatus == 0 { usleep(120_000) }
    }

    private func portConflict() -> String? {
        func bindCheck(_ type: Int32, _ port: UInt16, _ proto: String) -> Bool {
            let fd = socket(AF_INET, type, 0)
            guard fd >= 0 else { return true }
            defer { close(fd) }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: 0)
            let rc = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            return rc == 0
        }
        if !bindCheck(SOCK_DGRAM, 5684, "UDP") {
            return L.t("UDP 5684 已被占用（CastPlus.app 或另一个 Cast+ 接收端在运行，只能开一个）",
                       "UDP 5684 is in use (CastPlus.app or another Cast+ receiver is running; only one allowed)")
        }
        if !bindCheckTcpReuse(SOCK_STREAM, 62110) {
            return L.t("TCP 62110 已被占用（CastPlus.app 或另一个 Cast+ 接收端在运行，只能开一个）",
                       "TCP 62110 is in use (CastPlus.app or another Cast+ receiver is running; only one allowed)")
        }
        return nil
    }

    func start() {
        stop(keepStatus: true)
        guard PluginStore.shared.isInstalled(.castplus) else {
            lastError = L.t("Cast+ 插件未安装", "Cast+ plugin is not installed")
            status = lastError!
            return
        }
        reapStaleHelpers()
        guard let net = pickNetwork() else {
            lastError = L.t("没有可用的局域网 IPv4 地址", "No LAN IPv4 address available")
            status = lastError!
            return
        }
        if let conflict = portConflict() {
            lastError = conflict
            status = conflict
            Log.shared.error("castplus: \(conflict)")
            return
        }
        let profile = CastPlusProfile.find(AppModel.shared.settings.castPlusProfile)
        let viewMode = AppModel.shared.settings.castPlusViewMode
        guard let channel = NativeChannel(viewMode: viewMode, log: { line in
            Log.shared.info("castplus native: \(line)")
        }) else {
            lastError = L.t("无法创建原生播放通道（socketpair 失败）", "Cannot create native playback channel (socketpair failed)")
            status = lastError!
            return
        }
        let p = Process()
        p.executableURL = binaryURL
        p.currentDirectoryURL = castDir()
        p.arguments = [net.ip, "auto/\(net.prefix)", displayName(), "--ffplay", "/usr/bin/false",
                       "--fps", "\(profile.fps)", "--width", "\(profile.width)",
                       "--height", "\(profile.height)", "--bitrate", "\(profile.bitrate)"]
        var env = ProcessInfo.processInfo.environment
        env["CASTPLUS_APP_EVENTS"] = "1"
        env["CASTPLUS_TRUST"] = "1"
        env["CASTPLUS_NATIVE"] = "1"
        if AppModel.shared.settings.castPlusMirrorControl {
            env["CASTPLUS_MIRROR_TAP"] = "1"
        } else {
            env.removeValue(forKey: "CASTPLUS_MIRROR_TAP")
        }
        env["CASTPLUS_AAC_320"] = "1"
        env["CASTPLUS_DEVICE_ID"] = deviceID()
        env["CASTPLUS_AUDIO_RATE"] = "48000"
        env.removeValue(forKey: "CASTPLUS_MPV")
        env.removeValue(forKey: "CASTPLUS_MPV_SCRIPT")
        env.removeValue(forKey: "CASTPLUS_SIDES_SHADER")
        env.removeValue(forKey: "CASTPLUS_APP_EVENTS_AUTO")
        p.environment = env
        let out = Pipe()
        let err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = channel.receiver

        let token = UUID()
        activeToken = token
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                Task { @MainActor [weak self] in
                    guard let self, self.activeToken == token else { return }
                    self.processEnded(proc)
                }
            }
        }
        process = p
        self.channel = channel
        outputBuffer.removeAll()
        errorBuffer.removeAll()
        pin = nil
        pairingIP = nil
        lastError = nil
        isPlaying = false
        statsText = ""
        endpointText = "\(net.ip) · UDP 5684 / TCP 62110"
        status = L.t("正在启动…", "Starting…")
        do {
            try p.run()
        } catch {
            process = nil
            self.channel = nil
            lastError = L.t("Cast+ 启动失败：\(error.localizedDescription)", "Cast+ launch failed: \(error.localizedDescription)")
            status = lastError!
            Log.shared.error("castplus launch failed: \(error)")
            return
        }
        try? out.fileHandleForWriting.close()
        try? err.fileHandleForWriting.close()
        channel.start()
        isRunning = true
        status = L.t("等待手机投屏（设备名：\(displayName())）", "Waiting for phone (name: \(displayName()))")
        Log.shared.info("castplus viewMode=\(viewMode) mirrorDefault=\(AppModel.shared.settings.castPlusMirrorControl)")
        Log.shared.info("castplus started pid=\(p.processIdentifier) ip=\(net.ip)/\(net.prefix) profile=\(profile.id)")
        readStdout(out.fileHandleForReading, token: token)
        readStderr(err.fileHandleForReading, token: token)
    }

    private func readStdout(_ handle: FileHandle, token: UUID) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var pending = Data()
            while true {
                let block = handle.availableData
                if block.isEmpty { break }
                pending.append(block)
                while let pos = pending.firstIndex(of: 10) {
                    let line = Data(pending[..<pos])
                    pending.removeSubrange(...pos)
                    if let text = String(data: line, encoding: .utf8) {
                        DispatchQueue.main.async {
                            Task { @MainActor [weak self] in
                                guard let self, self.activeToken == token else { return }
                                self.handle(line: text.trimmingCharacters(in: .whitespacesAndNewlines))
                            }
                        }
                    }
                }
            }
        }
    }

    private func readStderr(_ handle: FileHandle, token: UUID) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var pending = Data()
            while true {
                let block = handle.availableData
                if block.isEmpty { break }
                pending.append(block)
                while let pos = pending.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                    let line = Data(pending[..<pos])
                    pending.removeSubrange(...pos)
                    if let text = String(data: line, encoding: .utf8), !text.isEmpty {
                        Log.shared.info("castplus err: \(text)")
                    }
                }
                if pending.count > 8192 { pending.removeAll() }
            }
        }
    }

    private func handle(line: String) {
        guard !line.isEmpty else { return }
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = obj["event"] as? String else {
            Log.shared.info("castplus: \(line)")
            return
        }
        switch event {
        case "ready":
            status = L.t("等待手机投屏（设备名：\(displayName())）", "Waiting for phone (name: \(displayName()))")
        case "pin":
            let code = (obj["pin"] as? String) ?? ""
            let ip = (obj["ip"] as? String) ?? ""
            pin = code
            pairingIP = ip
            status = L.t("配对码 \(code) · 请在手机上输入", "PIN \(code) · enter on your phone")
            pairWindow.show(pin: code, ip: ip)
            Notifier.notify(title: L.t("Cast+ 投屏配对码", "Cast+ pairing PIN"), body: "\(code) · \(ip)")
        case "paired":
            if let ip = pairingIP, !ip.isEmpty {
                CastTrustStore.shared.approve(ip: ip, name: "Cast+ 手机", protocolName: "Cast+")
            }
            status = L.t("已配对，正在建立画面连接…", "Paired, connecting video…")
            pairWindow.close()
            pin = nil
            pairingIP = nil
        case "stats":
            let fps = (obj["fps"] as? Double) ?? 0
            let audio = (obj["audio"] as? Double) ?? 0
            let mbps = (obj["mbps"] as? Double) ?? 0
            statsText = String(format: L.t("视频 %.0f fps · %.1f Mbps · 音频 %.0f fps", "Video %.0f fps · %.1f Mbps · audio %.0f fps"), fps, mbps, audio)
        case "playing":
            isPlaying = true
            Log.shared.info("castplus playing")
            status = L.t("投屏中（反控已开启，按 C 开关）", "Casting (reverse control on, press C to toggle)")
            pairWindow.close()
        case "ended":
            isPlaying = false
            status = L.t("投屏已结束，等待下次投屏", "Cast ended, waiting")
            pairWindow.close()
            pin = nil
            pairingIP = nil
        case "error", "fatal":
            let reason = (obj["reason"] as? String) ?? "unknown"
            lastError = reason
            status = L.t("会话错误：\(reason)", "Session error: \(reason)")
            Log.shared.error("castplus \(event): \(reason)")
        case "native_failed", "native_start_failed", "mpv_failed", "mpv_start_failed":
            lastError = event
            status = L.t("原生播放失败：\(event)", "Native playback failed: \(event)")
            Log.shared.error("castplus: \(event)")
        case "binding":
            let raw = (obj["status"] as? String) ?? ""
            Log.shared.info("castplus binding: \(raw)")
            switch raw {
            case "saved": bindingText = L.t("已绑定 · 下次自动免输码", "Bound · auto-auth next time")
            case "verified": bindingText = L.t("已通过设备认证（免输码重连）", "Device verified (PIN-free reconnect)")
            case "peer_unbound", "reported_unbound": bindingText = L.t("对方未绑定 · 需在手机输配对码", "Peer unbound · PIN needed on phone")
            case "fallback_pin", "retry_pin": bindingText = L.t("自动认证失败 · 已回退配对码", "Auto-auth failed · fallback to PIN")
            case "challenge": bindingText = L.t("正在验证设备绑定…", "Verifying device binding…")
            default: if !raw.isEmpty { bindingText = raw }
            }
        default:
            break
        }
    }

    private func processEnded(_ proc: Process) {
        guard proc === process else { return }
        process = nil
        channel?.stop()
        channel = nil
        isRunning = false
        isPlaying = false
        pin = nil
        pairingIP = nil
        pairWindow.close()
        if lastError == nil {
            status = L.t("接收端已停止", "Receiver stopped")
        }
        Log.shared.info("castplus exited status=\(proc.terminationStatus) lastError=\(lastError ?? "-")")
    }

    func resetIdentity() {
        let url = castDir().appendingPathComponent("castplus-device-id.txt")
        try? FileManager.default.removeItem(at: url)
        bindingText = L.t("未绑定（首次需输配对码）", "Not bound (first pairing needs PIN)")
        let wasEnabled = AppModel.shared.settings.castPlusEnabled
        stop(keepStatus: true)
        if wasEnabled { start() }
    }

    func openDataDir() {
        NSWorkspace.shared.open(castDir())
    }

    func sendBack() { send("back") }
    func sendHome() { send("home") }

    func stop(keepStatus: Bool = false) {
        activeToken = UUID()
        let p = process
        process = nil
        channel?.stop()
        channel = nil
        if let p, p.isRunning {
            p.terminate()
            let pid = p.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
                if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
            }
        }
        isRunning = false
        isPlaying = false
        pin = nil
        pairingIP = nil
        pairWindow.close()
        if !keepStatus {
            status = L.t("已停止", "Stopped")
            lastError = nil
        }
        Log.shared.info("castplus stop called")
    }

    func stopSync() {
        activeToken = UUID()
        let p = process
        process = nil
        channel?.stop()
        channel = nil
        if let p, p.isRunning {
            p.terminate()
            let pid = p.processIdentifier
            usleep(150_000)
            if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        }
        isRunning = false
        isPlaying = false
        pin = nil
        pairingIP = nil
        pairWindow.close()
        status = L.t("已停止", "Stopped")
    }

    func send(_ command: String) {
        guard let ch = channel else { return }
        if let data = (command + "\n").data(using: .utf8) {
            try? ch.commands.write(contentsOf: data)
        }
    }
}

/// 6 位配对码浮窗（显示 IP，配对成功/结束自动关闭）。
@MainActor
final class CastPlusPairWindow {
    private var window: NSPanel?
    private var pinLabel: NSTextField?
    private var infoLabel: NSTextField?

    func show(pin: String, ip: String) {
        if window == nil { build() }
        let formatted = pin.count == 6 ? "\(pin.prefix(3))  \(pin.suffix(3))" : pin
        pinLabel?.stringValue = formatted
        infoLabel?.stringValue = L.t("请求来自 \(ip) · 仅在手机上输入此码", "Request from \(ip) · enter this code only on your phone")
        window?.center()
        window?.orderFrontRegardless()
    }

    func close() {
        window?.orderOut(nil)
    }

    private func build() {
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 210),
                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L.t("Cast+ 投屏配对", "Cast+ Pairing")
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.backgroundColor = .windowBackgroundColor

        let title = NSTextField(labelWithString: L.t("在手机上输入配对码", "Enter the pairing code on your phone"))
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.alignment = .center
        title.frame = NSRect(x: 20, y: 158, width: 340, height: 24)

        let pin = NSTextField(labelWithString: "000  000")
        pin.font = .monospacedDigitSystemFont(ofSize: 42, weight: .bold)
        pin.alignment = .center
        pin.frame = NSRect(x: 20, y: 92, width: 340, height: 56)

        let info = NSTextField(labelWithString: "")
        info.font = .systemFont(ofSize: 12)
        info.textColor = .secondaryLabelColor
        info.alignment = .center
        info.lineBreakMode = .byTruncatingMiddle
        info.frame = NSRect(x: 20, y: 58, width: 340, height: 20)

        let hint = NSTextField(labelWithString: L.t("手机：控制中心 → 无线投屏 → 选择本机", "Phone: Control Center → Wireless Projection → pick this Mac"))
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor
        hint.alignment = .center
        hint.frame = NSRect(x: 20, y: 24, width: 340, height: 18)

        let content = NSView(frame: w.contentView!.bounds)
        content.addSubview(title)
        content.addSubview(pin)
        content.addSubview(info)
        content.addSubview(hint)
        w.contentView = content
        self.window = w
        self.pinLabel = pin
        self.infoLabel = info
    }
}
