import Foundation
import Darwin

struct SSDPDevice {
    let st: String   // NT / ST
    let usn: String
}

/// Minimal SSDP (UPnP discovery) responder for the spike.
/// - binds UDP 0.0.0.0:1900 with SO_REUSEPORT (coexists with Macast and other SSDP apps)
/// - joins 239.255.255.250 on every LAN interface
/// - answers M-SEARCH with 200 OK + LOCATION http://<iface-ip>:<httpPort>/description.xml
/// - announces ssdp:alive every 3s, ssdp:byebye on stop
final class SSDPService {
    static let multicastIP = "239.255.255.250"
    static let ssdpPort: UInt16 = 1900

    let uuid: String
    let httpPort: UInt16
    let server: String
    /// NVA 开启时同时按 B站「云视听小电视」的 SSDP 应答（USN uuid:atvbilibili&...），
    /// 手机 TVBox / 果多等 Bilibili cast 客户端才会把本机列进投屏设备。
    let nvaEnabled: Bool

    private var rxSock: Int32 = -1
    private var sendSocks: [(ip: String, fd: Int32)] = []
    private var interfaces: [NetInterface] = []
    private var devices: [SSDPDevice] = []
    private var running = false
    private var aliveTimer: DispatchSourceTimer?
    private var monitorTimer: DispatchSourceTimer?
    private var ifaceSignature = ""
    private var generation = 0
    private let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f
    }()

    init(uuid: String, httpPort: UInt16, server: String, nvaEnabled: Bool = false) {
        self.uuid = uuid
        self.httpPort = httpPort
        self.server = server
        self.nvaEnabled = nvaEnabled
        let u = "uuid:\(uuid)"
        devices = [
            SSDPDevice(st: "upnp:rootdevice", usn: "\(u)::upnp:rootdevice"),
            SSDPDevice(st: u, usn: u),
            SSDPDevice(st: "urn:schemas-upnp-org:device:MediaRenderer:1",
                       usn: "\(u)::urn:schemas-upnp-org:device:MediaRenderer:1"),
            SSDPDevice(st: "urn:schemas-upnp-org:service:RenderingControl:1",
                       usn: "\(u)::urn:schemas-upnp-org:service:RenderingControl:1"),
            SSDPDevice(st: "urn:schemas-upnp-org:service:ConnectionManager:1",
                       usn: "\(u)::urn:schemas-upnp-org:service:ConnectionManager:1"),
            SSDPDevice(st: "urn:schemas-upnp-org:service:AVTransport:1",
                       usn: "\(u)::urn:schemas-upnp-org:service:AVTransport:1"),
        ]
        if nvaEnabled {
            devices.append(SSDPDevice(st: "urn:app-bilibili-com:service:NirvanaControl:3",
                                      usn: "\(u)::urn:app-bilibili-com:service:NirvanaControl:3"))
        }
    }

    /// Interfaces SSDP may use: up IPv4 LAN interfaces minus `blockedInterfaces`
    /// plus `additionalInterfaces` (may name tunnels like utun*).
    private func resolveInterfaces() -> [NetInterface] {
        let s = SettingsStore.shared.settings
        var list = getIPv4Interfaces().filter { !s.blockedInterfaces.contains($0.name) }
        if !s.additionalInterfaces.isEmpty {
            let have = Set(list.map { $0.name })
            let extra = getIPv4Interfaces(includeTunnels: true)
                .filter { s.additionalInterfaces.contains($0.name) && !have.contains($0.name) }
            list += extra
        }
        return list
    }

    private func signature(_ list: [NetInterface]) -> String {
        list.map { "\($0.name)=\($0.ip)/\($0.netmask)" }.sorted().joined(separator: ",")
    }

    func start() {
        interfaces = resolveInterfaces()
        ifaceSignature = signature(interfaces)
        Log.shared.info("ifaces: " + interfaces.map { "\($0.name)=\($0.ip)/\($0.netmask)" }.joined(separator: ", "))

        rxSock = socket(AF_INET, SOCK_DGRAM, 0)
        guard rxSock >= 0 else {
            Log.shared.error("SSDP socket() failed errno=\(errno)")
            return
        }

        var yes: Int32 = 1
        setsockopt(rxSock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        let rp = setsockopt(rxSock, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        if rp != 0 {
            Log.shared.error("SO_REUSEPORT failed errno=\(errno)")
        }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(rxSock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.ssdpPort.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY

        let br = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(rxSock, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard br == 0 else {
            let e = errno
            Log.shared.error("SSDP bind 0.0.0.0:1900 failed errno=\(e) (\(String(cString: strerror(e))))")
            return
        }
        Log.shared.info("SSDP socket bound 0.0.0.0:1900 (SO_REUSEPORT=\(rp == 0 ? "ok" : "FAIL"))")

        let maddr = inet_addr(Self.multicastIP)
        for iface in interfaces {
            var mreq = ip_mreq()
            mreq.imr_multiaddr.s_addr = maddr
            mreq.imr_interface.s_addr = inet_addr(iface.ip)
            let r = setsockopt(rxSock, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mreq, socklen_t(MemoryLayout<ip_mreq>.size))
            if r != 0 {
                let e = errno
                Log.shared.error("IP_ADD_MEMBERSHIP \(iface.name)/\(iface.ip) failed errno=\(e) (\(String(cString: strerror(e))))")
                continue
            }
            Log.shared.info("SSDP joined 239.255.255.250 on \(iface.name)/\(iface.ip)")

            let s = socket(AF_INET, SOCK_DGRAM, 0)
            if s >= 0 {
                var ifAddr = in_addr()
                ifAddr.s_addr = inet_addr(iface.ip)
                setsockopt(s, IPPROTO_IP, IP_MULTICAST_IF, &ifAddr, socklen_t(MemoryLayout<in_addr>.size))
                var loop: UInt8 = 0
                setsockopt(s, IPPROTO_IP, IP_MULTICAST_LOOP, &loop, socklen_t(MemoryLayout<UInt8>.size))
                sendSocks.append((iface.ip, s))
            }
        }
        guard !sendSocks.isEmpty else {
            Log.shared.error("SSDP: no joined interface, discovery disabled")
            return
        }

        running = true
        generation += 1
        let gen = generation
        Thread.detachNewThread { [self] in self.receiveLoop(gen: gen) }
        notifyAlive(initial: true)

        // max-age is 66s → alive every 12s is plenty (was 3s = 20x redundant multicast on Wi-Fi)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
        timer.schedule(deadline: .now() + 12, repeating: 12)
        timer.setEventHandler { [weak self] in self?.notifyAlive(initial: false) }
        timer.resume()
        aliveTimer = timer

        // Macast's server monitor: watch for network changes (Wi-Fi switch, cable, sleep/wake)
        let mt = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
        mt.schedule(deadline: .now() + 10, repeating: 10)
        mt.setEventHandler { [weak self] in self?.checkInterfaces() }
        mt.resume()
        monitorTimer = mt
    }

    /// Network interfaces changed → byebye, rebind sockets on the new list, alive again.
    private func checkInterfaces() {
        guard running else { return }
        let now = resolveInterfaces()
        let sig = signature(now)
        if sig != ifaceSignature {
            Log.shared.info("SSDP interfaces changed → restart (old: [\(ifaceSignature)] new: [\(sig)])")
            stop()
            start()
        }
    }

    /// Test hook (MACASTSWIFT_DEBUG=forceifacecheck): pretend the interface list changed → restart path.
    func debugForceInterfaceCheck() {
        ifaceSignature = "__forced__"
        checkInterfaces()
    }

    func stop() {
        guard running else { return }
        running = false
        generation += 1
        aliveTimer?.cancel()
        aliveTimer = nil
        monitorTimer?.cancel()
        monitorTimer = nil
        for (_, fd) in sendSocks {
            for d in devices {
                let msg = "NOTIFY * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\n" +
                          "NT: \(d.st)\r\nNTS: ssdp:byebye\r\nUSN: \(d.usn)\r\n\r\n"
                sendVia(fd, msg, ip: Self.multicastIP, port: Self.ssdpPort)
            }
        }
        for (_, fd) in sendSocks { close(fd) }
        sendSocks.removeAll()
        if rxSock >= 0 { close(rxSock); rxSock = -1 }
        Log.shared.info("SSDP byebye sent")
    }

    // MARK: - receive

    private func receiveLoop(gen: Int) {
        var buf = [UInt8](repeating: 0, count: 2048)
        while running && generation == gen {
            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { ptr -> Int in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    buf.withUnsafeMutableBytes { raw in
                        recvfrom(rxSock, raw.baseAddress, raw.count, 0, sa, &fromLen)
                    }
                }
            }
            if n <= 0 {
                if n < 0 {
                    let e = errno
                    if e == EBADF { usleep(150_000); continue }
                    if e == EAGAIN || e == EWOULDBLOCK || e == EINTR || e == ETIMEDOUT { continue }
                    Log.shared.error("recvfrom errno=\(e) (\(String(cString: strerror(e))))")
                }
                continue
            }
            let data = Data(buf[0..<n])
            guard let text = String(data: data, encoding: .utf8) else { continue }
            handleDatagram(text, from: from)
        }
    }

    private var lastNoMatchLog = Date.distantPast

    private func handleDatagram(_ text: String, from: sockaddr_in) {
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first, first.contains("M-SEARCH") else { return }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let idx = line.firstIndex(of: ":") else { continue }
            let k = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
            let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
            headers[k] = v
        }
        let st = headers["st"] ?? ""
        let host = String(cString: inet_ntoa(from.sin_addr))
        let srcPort = UInt16(bigEndian: from.sin_port)

        var matched: [SSDPDevice] = []
        if st == "ssdp:all" {
            matched = devices
        } else {
            matched = devices.filter { $0.st == st }
        }

        guard let iface = interfaces.first(where: { sameSubnet($0.ip, host, mask: $0.netmask) }) ?? interfaces.first else { return }
        let location = "http://\(iface.ip):\(httpPort)/description.xml"

        // Bilibili TV（云视听小电视）式应答：手机端按 USN uuid:atvbilibili& 识别
        let biliKnown = ["ssdp:all", "upnp:rootdevice", "urn:schemas-upnp-org:device:MediaRenderer:1",
                         "urn:app-bilibili-com:service:NirvanaControl:3",
                         "urn:schemas-upnp-org:service:AVTransport:1", "uuid:\(uuid)"]
        if nvaEnabled && (biliKnown.contains(st) || st.hasPrefix("urn:app-bilibili-com")) {
            // 与 tvbox-silicon / 云视听小电视 完全一致的应答（单包，无标准 UPnP 重复包：
            // 手机果多/B站 SDK 同一 M-SEARCH 收到第二个 USN 会被覆盖/忽略）
            let resp = [
                "HTTP/1.1 200 OK",
                "LOCATION: \(location)",
                "CACHE-CONTROL: max-age=30",
                "SERVER: Linux/3.0.0 UPnP/1.0 Platinum/1.0.5.13",
                "EXT:",
                "BOOTID.UPNP.ORG: 1669443520",
                "CONFIGID.UPNP.ORG: 10177363",
                "USN: uuid:atvbilibili&\(uuid)::upnp:rootdevice",
                "ST: upnp:rootdevice",
                "DATE: \(dateFmt.string(from: Date()))",
                "", ""
            ].joined(separator: "\r\n")
            let sent = sendVia(rxSock, resp, ip: host, port: srcPort)
            Log.shared.info("M-SEARCH from \(host):\(srcPort) st=\(st) → 200 OK Bilibili TV (USN atvbilibili&) sendto=\(sent)")
            return
        }
        guard !matched.isEmpty else {
            // LAN devices probe every few seconds — aggregate instead of one log write per datagram
            let now = Date()
            if now.timeIntervalSince(lastNoMatchLog) > 60 {
                lastNoMatchLog = now
                Log.shared.info("M-SEARCH from \(host):\(srcPort) st=\(st) → no match (no-match logs throttled to 1/min)")
            }
            return
        }
        for d in matched {
            let resp = [
                "HTTP/1.1 200 OK",
                "CACHE-CONTROL: max-age=1800",
                "DATE: \(dateFmt.string(from: Date()))",
                "EXT:",
                "LOCATION: \(location)",
                "SERVER: \(server)",
                "ST: \(d.st)",
                "USN: \(d.usn)",
                "", ""
            ].joined(separator: "\r\n")
            let sent = sendVia(rxSock, resp, ip: host, port: srcPort)
            Log.shared.info("M-SEARCH from \(host):\(srcPort) st=\(st) → 200 OK ST=\(d.st) (LOCATION \(location)) sendto=\(sent)")
        }
    }

    // MARK: - notify

    private func notifyAlive(initial: Bool) {
        for (ip, fd) in sendSocks {
            let location = "http://\(ip):\(httpPort)/description.xml"
            for d in devices {
                let msg = "NOTIFY * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\n" +
                          "CACHE-CONTROL: max-age=66\r\nLOCATION: \(location)\r\n" +
                          "SERVER: \(server)\r\nNT: \(d.st)\r\nNTS: ssdp:alive\r\nUSN: \(d.usn)\r\n\r\n"
                sendVia(fd, msg, ip: Self.multicastIP, port: Self.ssdpPort)
            }
        }
        if initial {
            Log.shared.info("SSDP ssdp:alive sent (6 devices × \(sendSocks.count) iface)")
        }
    }

    // MARK: - raw send

    @discardableResult
    private func sendVia(_ fd: Int32, _ msg: String, ip: String, port: UInt16) -> Int {
        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = port.bigEndian
        dest.sin_addr.s_addr = inet_addr(ip)
        let data = Data(msg.utf8)
        return withUnsafePointer(to: &dest) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                data.withUnsafeBytes { raw in
                    sendto(fd, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }
}
