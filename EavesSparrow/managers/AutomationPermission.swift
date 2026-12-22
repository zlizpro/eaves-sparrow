import Foundation
import Carbon

/// 自动化（AppleEvents）权限：用 `AEDeterminePermissionToAutomateTarget` 查询/请求针对具体目标 App
/// 的 Automation TCC 状态（macOS 10.14+），不再靠「用到时才知道」。
enum AutomationPermission {
    /// 我们实际会通过 AppleScript / AppleEvents 控制的目标
    static let targets: [(name: String, bundleID: String)] = [
        ("备忘录", "com.apple.Notes"),
        ("音乐", "com.apple.Music"),
    ]

    enum State {
        case authorized, denied, notDetermined, unknown
    }

    /// 查询/请求单个目标的状态。askUser=true 时若未决定会弹系统自动化授权框（阻塞到用户选择）。
    static func status(forBundleID bundleID: String, askUser: Bool = false) -> State {
        var target = AEDesc()
        let data = Array(bundleID.utf8)
        let err = data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> OSStatus in
            let createErr = AECreateDesc(DescType(typeApplicationBundleID), buf.baseAddress, data.count, &target)
            if createErr != noErr { return OSStatus(createErr) }
            return AEDeterminePermissionToAutomateTarget(
                &target, AEEventClass(typeWildCard), AEEventID(typeWildCard), askUser)
        }
        AEDisposeDesc(&target)
        switch err {
        case noErr: return .authorized            // 0
        case -1743: return .denied                 // errAEEventNotPermitted
        case -1744: return .notDetermined          // errAEEventWouldRequireUserConsent
        default: return .unknown                   // 含 procNotFound 等
        }
    }

    static func combined(askUser: Bool = false) -> State {
        let states = targets.map { status(forBundleID: $0.bundleID, askUser: askUser) }
        if states.allSatisfy({ $0 == .authorized }) { return .authorized }
        if states.contains(.denied) { return .denied }
        if states.contains(.notDetermined) { return .notDetermined }
        return .unknown
    }

    private static func detach<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: work())
            }
        }
    }

    static func combinedAsync(askUser: Bool = false) async -> State {
        await detach { combined(askUser: askUser) }
    }

    /// 逐个目标请求（会弹系统授权框），返回合并后的状态。
    /// 注意：AEDeterminePermissionToAutomateTarget 对「没运行的目标 App」返回 procNotFound(-600)、不弹框，
    /// 所以未运行的目标先悄悄 `open -g -b <bundle>` 启动一下再请求。
    static func requestAllAsync() async -> State {
        await detach {
            for t in targets {
                var st = status(forBundleID: t.bundleID, askUser: false)
                if st == .denied || st == .authorized { continue }
                if st == .unknown {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    p.arguments = ["-g", "-b", t.bundleID]
                    try? p.run(); p.waitUntilExit()
                    for _ in 0..<10 {
                        Thread.sleep(forTimeInterval: 0.3)
                        st = status(forBundleID: t.bundleID, askUser: false)
                        if st != .unknown { break }
                    }
                }
                if st == .notDetermined {
                    _ = status(forBundleID: t.bundleID, askUser: true)
                }
            }
            return combined()
        }
    }
}

/// 本地网络权限：macOS 没有查询它状态的 API，弹框只在 App 第一次真正访问局域网时出现。
/// 这里提供一个「触发」方法：发一条 SSDP M-SEARCH（UDP 组播），让系统弹本地网络授权框。
enum LocalNetworkProbe {
    static func trigger() {
        DispatchQueue.global(qos: .userInitiated).async {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { return }
            defer { close(fd) }
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = UInt16(1900).bigEndian
            inet_pton(AF_INET, "239.255.255.250", &addr.sin_addr)
            let msg = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n"
            _ = msg.withCString { cstr in
                sendto(fd, cstr, strlen(cstr), 0,
                       withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { $0 } },
                       socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }
}
