import AppKit
import Combine
import Foundation

/// 统一的投屏设备信任层：Cast+ 配对成功、网页配对码通过后记录设备 IP，
/// DLNA / NVA 等无 PIN 字段的协议按这份名单放行，设置页可查看并移除。
final class CastTrustStore: ObservableObject {
    struct Device: Codable, Equatable, Identifiable, Sendable {
        var ip: String
        var name: String
        var protocolName: String
        var userAgent: String?
        var addedAt: Double
        var id: String { ip }
    }

    private struct Persisted: Codable {
        var pairingRequired: Bool
        var devices: [Device]
    }

    static let shared = CastTrustStore(folder: "EavesSparrow/Cast")

    @Published private(set) var devices: [Device] = []
    @Published private(set) var pairingRequired: Bool = true
    @Published private(set) var pairingCode: String?
    @Published private(set) var pairingExpiresAt: Date?
    /// 当前投屏 HTTP 端口（配对页面地址用）。
    var pairHTTPPort: UInt16 = 0

    private let fileURL: URL
    private let lock = NSLock()
    private var lockedDevices: [Device] = []
    private var lockedRequired = true
    private var _code: String?
    private var _expires: Date?

    private static let codeTTL: TimeInterval = 300

    init(folder: String) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent(folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("cast-trust.json")
        if let data = try? Data(contentsOf: fileURL),
           let p = try? JSONDecoder().decode(Persisted.self, from: data) {
            devices = p.devices
            pairingRequired = p.pairingRequired
            lockedDevices = p.devices
            lockedRequired = p.pairingRequired
        }
    }

    func isTrusted(ip: String) -> Bool {
        let ip = Self.normalize(ip)
        lock.lock(); defer { lock.unlock() }
        if !lockedRequired { return true }
        return lockedDevices.contains { Self.normalize($0.ip) == ip }
    }

    private let confirmLock = NSLock()
    private var confirmingIP: String?

    /// 首次确认：新设备第一次投屏时在 Mac 弹窗，允许后自动记住；6 秒无操作自动拒绝。
    func confirmNewDevice(ip: String, userAgent: String?, protocolName: String) -> Bool {
        let normalized = Self.normalize(ip)
        if isTrusted(ip: normalized) { return true }
        confirmLock.lock()
        if confirmingIP != nil { confirmLock.unlock(); return false }
        confirmingIP = normalized
        confirmLock.unlock()
        defer { confirmLock.lock(); confirmingIP = nil; confirmLock.unlock() }

        let ua = userAgent ?? ""
        let detail = "\(normalized) · \(protocolName)" + (ua.isEmpty ? "" : "\n\(Self.deviceName(from: ua))")
        var allowed = false
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            NSSound.beep()
            NSApp.requestUserAttention(.criticalRequest)
            let alert = NSAlert()
            alert.messageText = "新设备请求投屏"
            alert.informativeText = "\(detail)\n\n允许后会自动记住这台设备，以后不再询问。"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "允许并记住")
            alert.addButton(withTitle: "拒绝")
            var finished = false
            let timer = Timer(timeInterval: 6.0, repeats: false) { _ in
                if !finished { finished = true; NSApp.stopModal(withCode: .cancel) }
            }
            RunLoop.current.add(timer, forMode: .common)
            alert.layout()
            let resp = NSApp.runModal(for: alert.window)
            finished = true
            timer.invalidate()
            alert.window.orderOut(nil)
            allowed = (resp == .alertFirstButtonReturn)
            sem.signal()
        }
        if sem.wait(timeout: .now() + 7) == .success, allowed {
            approve(ip: normalized, name: Self.deviceName(from: userAgent), protocolName: protocolName, userAgent: userAgent)
            return true
        }
        return false
    }

    func startPairing() -> String {
        let code = String(format: "%06d", Int.random(in: 0...999_999))
        let expires = Date().addingTimeInterval(Self.codeTTL)
        lock.lock()
        _code = code
        _expires = expires
        lock.unlock()
        onMain { self.pairingCode = code; self.pairingExpiresAt = expires }
        return code
    }

    func activePairingCode() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let code = _code, let exp = _expires, exp > Date() else { return nil }
        return code
    }

    func verifyAndApprove(code: String, ip: String, userAgent: String?) -> Bool {
        let input = code.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        guard let active = _code, let exp = _expires, exp > Date(), active == input else {
            lock.unlock()
            return false
        }
        _code = nil
        _expires = nil
        let normalized = Self.normalize(ip)
        if let idx = lockedDevices.firstIndex(where: { Self.normalize($0.ip) == normalized }) {
            lockedDevices[idx].addedAt = Date().timeIntervalSince1970
            lockedDevices[idx].userAgent = userAgent ?? lockedDevices[idx].userAgent
        } else {
            lockedDevices.append(Device(ip: normalized, name: Self.deviceName(from: userAgent),
                                   protocolName: "网页配对", userAgent: userAgent,
                                   addedAt: Date().timeIntervalSince1970))
        }
        let snapshot = lockedDevices
        let persisted = Persisted(pairingRequired: lockedRequired, devices: snapshot)
        lock.unlock()
        persist(persisted)
        onMain { self.devices = snapshot; self.pairingCode = nil; self.pairingExpiresAt = nil }
        return true
    }

    func approve(ip: String, name: String, protocolName: String, userAgent: String? = nil) {
        let normalized = Self.normalize(ip)
        guard !normalized.isEmpty else { return }
        lock.lock()
        if let idx = lockedDevices.firstIndex(where: { Self.normalize($0.ip) == normalized }) {
            lockedDevices[idx].name = name
            lockedDevices[idx].protocolName = protocolName
            lockedDevices[idx].addedAt = Date().timeIntervalSince1970
            if let userAgent { lockedDevices[idx].userAgent = userAgent }
        } else {
            lockedDevices.append(Device(ip: normalized, name: name, protocolName: protocolName,
                                   userAgent: userAgent, addedAt: Date().timeIntervalSince1970))
        }
        let snapshot = lockedDevices
        let persisted = Persisted(pairingRequired: lockedRequired, devices: snapshot)
        lock.unlock()
        persist(persisted)
        onMain { self.devices = snapshot }
    }

    func remove(ip: String) {
        let normalized = Self.normalize(ip)
        lock.lock()
        lockedDevices.removeAll { Self.normalize($0.ip) == normalized }
        let snapshot = lockedDevices
        let persisted = Persisted(pairingRequired: lockedRequired, devices: snapshot)
        lock.unlock()
        persist(persisted)
        onMain { self.devices = snapshot }
    }

    func removeAll() {
        lock.lock()
        lockedDevices.removeAll()
        let persisted = Persisted(pairingRequired: lockedRequired, devices: [])
        lock.unlock()
        persist(persisted)
        onMain { self.devices = [] }
    }

    func setPairingRequired(_ on: Bool) {
        lock.lock()
        lockedRequired = on
        let persisted = Persisted(pairingRequired: on, devices: lockedDevices)
        lock.unlock()
        persist(persisted)
        onMain { self.pairingRequired = on }
    }

    private func persist(_ p: Persisted) {
        let data = try? JSONEncoder().encode(p)
        if let data { try? data.write(to: fileURL, options: .atomic) }
    }

    private func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread { block() } else { DispatchQueue.main.async(execute: block) }
    }

    private static func normalize(_ ip: String) -> String {
        var s = ip.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("::ffff:") { s = String(s.dropFirst(7)) }
        return s
    }

    private static func deviceName(from ua: String?) -> String {
        guard let ua, !ua.isEmpty else { return "局域网设备" }
        if ua.contains("iPhone") { return "iPhone" }
        if ua.contains("iPad") { return "iPad" }
        if ua.contains("Android") { return "Android 设备" }
        if ua.contains("Macintosh") { return "Mac" }
        return String(ua.prefix(32))
    }
}
