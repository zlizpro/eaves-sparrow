import Foundation
import Darwin

struct NetInterface {
    let name: String
    let ip: String
    let netmask: String
}

/// IPv4, up, non-loopback, non-link-local interfaces (what SSDP should join / advertise on).
/// `includeTunnels` also returns utun/awdl/llw (used for the user's AdditionalInterfaces list).
func getIPv4Interfaces(includeTunnels: Bool = false) -> [NetInterface] {
    var result: [NetInterface] = []
    var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return result }
    defer { freeifaddrs(ifaddrPtr) }

    var ptr: UnsafeMutablePointer<ifaddrs>? = first
    while let p = ptr {
        defer { ptr = p.pointee.ifa_next }
        let flags = Int32(p.pointee.ifa_flags)
        guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
        guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }

        let name = String(cString: p.pointee.ifa_name)
        // skip point-to-point tunnels and Apple peer-to-peer radios: not LAN media endpoints
        if !includeTunnels {
            let skipped = ["utun", "awdl", "llw", "anpi", "feth", "bridge", "ap", "gif", "stf"]
            if skipped.contains(where: { name.hasPrefix($0) }) { continue }
        }

        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count),
                          nil, 0, NI_NUMERICHOST) == 0 else { continue }
        let ip = String(cString: host)
        if ip.hasPrefix("169.254.") || ip.hasPrefix("127.") || ip.hasPrefix("198.18.") || ip.hasPrefix("198.19.") { continue }

        var mask = "255.255.255.0"
        if let nm = p.pointee.ifa_netmask {
            var m = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(nm, socklen_t(nm.pointee.sa_len), &m, socklen_t(m.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                mask = String(cString: m)
            }
        }
        result.append(NetInterface(name: name, ip: ip, netmask: mask))
    }
    return result
}

func ipv4ToHostOrder(_ ip: String) -> UInt32 {
    var addr = in_addr()
    guard inet_pton(AF_INET, ip, &addr) == 1 else { return 0 }
    return UInt32(bigEndian: addr.s_addr)
}

func sameSubnet(_ a: String, _ b: String, mask: String) -> Bool {
    let m = ipv4ToHostOrder(mask)
    return (ipv4ToHostOrder(a) & m) == (ipv4ToHostOrder(b) & m)
}
