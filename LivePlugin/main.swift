//
//  eaves-live — 檐雀「电视直播」插件 CLI
//
//  职责：自动发现公开 IPTV 直播源 → 合并去重 → 验证（m3u8 播放列表 + 首个分片，可选 ffprobe）
//        → 按频道写回 channels.json（主程序 LiveWindow 读取播放）。
//
//  子命令：
//    update [--concurrency N] [--timeout S] [--keep N] [--no-ffprobe]
//        拉取 sources.json 里启用的源 → 验证 → 写 channels.json；stdout 逐行输出进度
//    list [--group 分组] [--json]
//        打印已缓存的频道（验证结果）
//    verify <url> [...]
//        验证单个/多个直播地址，输出 JSON
//    sources
//        打印 sources.json（没有就创建默认源）
//
//  数据目录：~/Library/Application Support/EavesSparrow/Live/
//    sources.json  — {"sources":[{"name":"...","url":"...","enabled":true}]}（url 可为 http/https 或本地 m3u 路径）
//    channels.json — {"updatedAt":123,"channels":[{"id","name","group","logo","sources":[{url,ok,ms,height,codec}]}]}
//

import Foundation

// MARK: - 输出

func emit(_ s: String) {
    FileHandle.standardOutput.write((s + "\n").data(using: .utf8)!)
}
func emitErr(_ s: String) {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
}

// MARK: - 模型

struct SourceEntry: Codable {
    var name: String
    var url: String
    var enabled: Bool?
    // 自动发现 / 官方目录来源的元数据（旧版 App/插件忽略未知字段即可）
    var auto: Bool?
    var autoKind: String?       // "catalog" | "discover"
    var discoveredAt: Int?
    var lastHits: Int?
    var failures: Int?
}
struct SourcesFile: Codable {
    var sources: [SourceEntry]
    var ignoredUrls: [String]?
    var lastDiscoverAt: Int?
    var lastDiscoverAdded: Int?
    var lastDiscoverSkipped: Int?
}
struct ChannelSource: Codable {
    var url: String
    var ok: Bool
    var ms: Int
    var height: Int?
    var codec: String?
}
struct LiveChannelOut: Codable {
    var id: String
    var name: String
    var group: String
    var logo: String?
    var sources: [ChannelSource]
}
struct ChannelsFile: Codable {
    var updatedAt: Int
    var elapsedSec: Int
    var totalCandidates: Int
    var channels: [LiveChannelOut]
}

// MARK: - 环境

let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser

let dataDir: URL = {
    if let d = ProcessInfo.processInfo.environment["EAVES_LIVE_DIR"], !d.isEmpty {
        return URL(fileURLWithPath: d, isDirectory: true)
    }
    return home.appendingPathComponent("Library/Application Support/EavesSparrow/Live", isDirectory: true)
}()
let sourcesURL = dataDir.appendingPathComponent("sources.json")
let channelsURL = dataDir.appendingPathComponent("channels.json")

try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)

let defaultSources: [SourceEntry] = [
    SourceEntry(name: "iptv-org 中国", url: "https://iptv-org.github.io/iptv/countries/cn.m3u", enabled: true),
    SourceEntry(name: "iptv-org 香港", url: "https://iptv-org.github.io/iptv/countries/hk.m3u", enabled: true),
    SourceEntry(name: "iptv-org 台湾", url: "https://iptv-org.github.io/iptv/countries/tw.m3u", enabled: true),
    SourceEntry(name: "YanG-1989 Gather", url: "https://raw.githubusercontent.com/YanG-1989/m3u/main/Gather.m3u", enabled: true),
    SourceEntry(name: "vbskycn iptv4", url: "https://raw.githubusercontent.com/vbskycn/iptv/master/tv/iptv4.m3u", enabled: true),
    SourceEntry(name: "Kimentanm aptv", url: "https://raw.githubusercontent.com/Kimentanm/aptv/master/m3u/iptv.m3u", enabled: true),
    SourceEntry(name: "best-fan 直播源（镜像）", url: "https://gh.bravetimes.cn/https://raw.githubusercontent.com/best-fan/iptv-sources/master/cn_all_status.m3u8", enabled: true),
    SourceEntry(name: "best-fan 直播源", url: "https://raw.githubusercontent.com/best-fan/iptv-sources/master/cn_all_status.m3u8", enabled: true),
]

func loadSourcesFile() -> SourcesFile {
    if let d = try? Data(contentsOf: sourcesURL),
       let f = try? JSONDecoder().decode(SourcesFile.self, from: d), !f.sources.isEmpty {
        return f
    }
    let f = SourcesFile(sources: defaultSources)
    saveSourcesFile(f)
    return f
}

func loadSources() -> [SourceEntry] { loadSourcesFile().sources }

func saveSourcesFile(_ f: SourcesFile) {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    if let d = try? enc.encode(f) {
        try? d.write(to: sourcesURL, options: .atomic)
    }
}

func saveSources(_ sources: [SourceEntry]) {
    var f = loadSourcesFile()
    f.sources = sources
    saveSourcesFile(f)
}

func normalizeSourceURL(_ u: String) -> String {
    var t = u.trimmingCharacters(in: .whitespacesAndNewlines)
    while t.count > 1 && t.hasSuffix("/") { t.removeLast() }
    return t
}

// MARK: - 抓取（curl 子进程，统一超时；返回状态码 / 耗时 / 前若干字节）

struct FetchResult {
    let code: Int
    let ms: Int
    let bytes: Int
    let text: String
    let looksBinary: Bool
    /// curl -L 跟随跳转后的最终 URL（用于解析 m3u8 里的相对路径）
    var finalURL: String = ""
}

func curlFetch(_ url: String, timeout: Double, range: String?) -> FetchResult {
    let tmp = NSTemporaryDirectory() + "eaves-live-\(UUID().uuidString).tmp"
    defer { try? fm.removeItem(atPath: tmp) }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    var args = [
        "-sS", "-L", "--max-time", String(format: "%.1f", timeout),
        "-A", "Lavf/61.7.100",
        "-o", tmp, "-w", "%{http_code} %{time_total} %{url_effective}",
    ]
    if let r = range { args += ["-r", r] }
    args.append(url)
    p.arguments = args
    let outPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = FileHandle.nullDevice
    let start = Date()
    do { try p.run() } catch { return FetchResult(code: 0, ms: 0, bytes: 0, text: "", looksBinary: false) }
    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let elapsedMs = Int((Date().timeIntervalSince(start) * 1000).rounded())
    let out = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let comps = out.split(separator: " ")
    let code = comps.count > 0 ? Int(comps[0]) ?? 0 : 0
    let tSec = comps.count > 1 ? Double(comps[1]) ?? 0 : 0
    let ms = tSec > 0 ? Int((tSec * 1000).rounded()) : elapsedMs
    let finalURL = comps.count > 2 ? comps.dropFirst(2).joined(separator: " ") : url
    let data = (try? Data(contentsOf: URL(fileURLWithPath: tmp))) ?? Data()
    let text = String(decoding: data.prefix(262144), as: UTF8.self)
    // 二进制判断（前 2KB 里出现控制字符的比例）：用来识别"地理限制/错误提示"这类文本假流
    let head = data.prefix(2048)
    var ctrl = 0
    for b in head where b < 0x09 || (b > 0x0D && b < 0x20) { ctrl += 1 }
    let looksBinary = !head.isEmpty && Double(ctrl) / Double(head.count) > 0.02
    return FetchResult(code: code, ms: ms, bytes: data.count, text: text, looksBinary: looksBinary, finalURL: finalURL)
}

func fetchSource(_ entry: SourceEntry) -> String? {
    let u = entry.url.trimmingCharacters(in: .whitespacesAndNewlines)
    if u.lowercased().hasPrefix("http://") || u.lowercased().hasPrefix("https://") {
        let r = curlFetch(u, timeout: 20, range: nil)
        guard r.code == 200, r.bytes > 0 else {
            emitErr("WARN fetch failed \(u) code=\(r.code)")
            return nil
        }
        return r.text
    }
    var path = u
    if path.hasPrefix("file://") { path = String(path.dropFirst("file://".count)) }
    path = (path as NSString).expandingTildeInPath
    return (try? String(contentsOfFile: path, encoding: .utf8))
}

// MARK: - M3U 解析 & 归一化

struct RawEntry {
    let name: String
    let group: String
    let logo: String?
    let url: String
}

func parseM3U(_ text: String) -> [RawEntry] {
    var out: [RawEntry] = []
    var pendingAttrs: [String: String] = [:]
    var pendingName: String?
    var pendingLogo: String?
    var pendingGroup: String = ""
    let attrRe = try! NSRegularExpression(pattern: "([A-Za-z0-9_-]+)=\"([^\"]*)\"")
    for rawLine in text.components(separatedBy: .newlines) {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty { continue }
        if line.hasPrefix("#EXTINF") {
            pendingAttrs = [:]
            let ns = line as NSString
            for m in attrRe.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                if m.numberOfRanges >= 3 {
                    pendingAttrs[ns.substring(with: m.range(at: 1)).lowercased()] = ns.substring(with: m.range(at: 2))
                }
            }
            if let comma = line.lastIndex(of: ",") {
                pendingName = String(line[line.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
            } else {
                pendingName = pendingAttrs["tvg-name"] ?? "未命名"
            }
            pendingLogo = pendingAttrs["tvg-logo"].flatMap { $0.isEmpty ? nil : $0 }
            pendingGroup = pendingAttrs["group-title"] ?? ""
            continue
        }
        if line.hasPrefix("#EXTGRP:") {
            pendingGroup = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespaces)
            continue
        }
        if line.hasPrefix("#") { continue }
        guard line.lowercased().hasPrefix("http") else {
            // 跳过 rtmp/rtsp/udp 等（mpv 能播但校验/合并策略先只收 http）
            if !line.isEmpty { pendingName = nil }
            continue
        }
        let name = (pendingName ?? pendingAttrs["tvg-name"] ?? "").trimmingCharacters(in: .whitespaces)
        if !name.isEmpty {
            out.append(RawEntry(name: name, group: pendingGroup, logo: pendingLogo, url: line))
        }
        pendingName = nil
        pendingAttrs = [:]
        pendingLogo = nil
        pendingGroup = ""
    }
    return out
}

/// 频道名归一化：去括号注释/清晰度后缀 → CCTV 统一成 CCTV-N → 返回规范 key。
func normalizeChannel(_ raw: String) -> String? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return nil }
    s = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
    for p in ["（[^）]*）", "\\([^)]*\\)", "「[^」]*」", "【[^】]*】", "\\[[^\\]]*\\]"] {
        s = s.replacingOccurrences(of: p, with: "", options: .regularExpression)
    }
    s = s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "_", with: "-")
    let cnNums: [(String, String)] = [
        ("十五", "15"), ("十四", "14"), ("十三", "13"), ("十二", "12"), ("十一", "11"),
        ("十", "10"), ("九", "9"), ("八", "8"), ("七", "7"), ("六", "6"),
        ("五", "5"), ("四", "4"), ("三", "3"), ("二", "2"), ("一", "1"),
    ]
    for (cn, num) in cnNums where s.contains("央视\(cn)套") {
        s = s.replacingOccurrences(of: "央视\(cn)套", with: "CCTV\(num)")
        break
    }
    let upper = s.uppercased()
    if upper.hasPrefix("CCTV") {
        var rest = String(upper.dropFirst(4))
        while let f = rest.first, f == "-" || f == " " || f == "_" { rest.removeFirst() }
        var plus = false
        if rest.hasPrefix("+") { plus = true; rest.removeFirst() }
        let digits = rest.prefix { $0.isNumber }
        if !digits.isEmpty {
            rest.removeFirst(digits.count)
            if rest.hasPrefix("+") || rest.hasPrefix("PLUS") {
                plus = true
                rest.removeFirst(rest.hasPrefix("+") ? 1 : 4)
            }
            if rest.hasPrefix("K"), digits == "4" || digits == "8" {
                return "CCTV-\(digits)K"
            }
            rest = stripQualitySuffix(rest)
            let suffix = rest.isEmpty ? "" : " \(rest)"
            return "CCTV-\(digits)\(plus ? "+" : "")\(suffix)"
        }
        if rest.hasPrefix("4K") || rest.hasPrefix("8K") { return "CCTV-" + String(rest.prefix(2)) }
    } else if upper.contains("CCTV5+") || upper.contains("体育赛事") {
        return "CCTV-5+"
    }
    let t = stripQualitySuffix(upper).trimmingCharacters(in: CharacterSet(charactersIn: "-·•| "))
    guard !t.isEmpty, t.count <= 28 else { return nil }
    // 过滤明显不是频道的条目
    let junk = ["支持作者", "公告", "广告", "测试", "请勿", "直播源", "声明", "↑", "↓", "QQ群", "微信"]
    if junk.contains(where: { t.contains($0) }) { return nil }
    return t
}

func stripQualitySuffix(_ s: String) -> String {
    var t = s
    let suffixes = ["高清", "超清", "蓝光", "蓝清", "标清", "原画", "流畅", "测试",
                    "FHD", "UHD", "HDR", "HD", "SD", "4K", "8K", "60帧"]
    var changed = true
    while changed {
        changed = false
        for suf in suffixes where t.hasSuffix(suf) {
            t = String(t.dropLast(suf.count))
            changed = true
        }
    }
    return t.trimmingCharacters(in: .whitespacesAndNewlines)
}

func classifyGroup(_ name: String, hint: String) -> String {
    if name.hasPrefix("CCTV") || name.contains("央视") { return "央视" }
    if name.contains("卫视") { return "卫视" }
    let hkTw = ["凤凰", "翡翠", "明珠", "TVB", "无线", "澳视", "澳亚", "莲花", "东森", "中天",
                "华视", "台视", "民视", "三立", "八大", "纬来", "龙华", "靖天", "非凡", "年代", "中视", "公视", "RTHK", "Viu", "HOY"]
    if hkTw.contains(where: { name.contains($0) }) { return "港澳台" }
    if hint.contains("港澳") || hint.contains("台湾") || hint.contains("香港") { return "港澳台" }
    if hint.contains("央视") || hint.contains("央视频道") { return "央视" }
    if hint.contains("卫视") { return "卫视" }
    return "地方"
}

let groupOrder = ["央视", "卫视", "地方", "港澳台", "其他"]
func groupRank(_ g: String) -> Int { groupOrder.firstIndex(of: g) ?? 99 }

/// 只保留真正的央视（CCTV 数字频道 / CCTV-4K/8K / CGTN）和 卫视（名称含「卫视」）。
/// 不信任 M3U 里的 group-title（很多列表把付费频道/地方台也标成央视/卫视）。
func isWantedChannel(_ name: String) -> Bool {
    let upper = name.uppercased()
    if upper.hasPrefix("CCTV") {
        var rest = String(upper.dropFirst(4))
        while let f = rest.first, f == "-" || f == " " || f == "_" { rest.removeFirst() }
        if let f = rest.first, f.isNumber { return true }
        return false
    }
    if upper.hasPrefix("CGTN") { return true }
    return name.contains("卫视")
}

// MARK: - 验证

struct ProbeResult {
    var ok: Bool
    var ms: Int
    var height: Int?
    var codec: String?
}

struct Variant {
    let url: String
    let bandwidth: Int
}

func parseVariants(_ text: String) -> [Variant] {
    var out: [Variant] = []
    var bandwidth = 0
    for raw in text.components(separatedBy: .newlines) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("#EXT-X-STREAM-INF") {
            bandwidth = 0
            if let r = line.range(of: "BANDWIDTH=") {
                let tail = line[r.upperBound...]
                let digits = tail.prefix { $0.isNumber }
                bandwidth = Int(digits) ?? 0
            }
            continue
        }
        if line.isEmpty || line.hasPrefix("#") { continue }
        if line.lowercased().hasPrefix("http") || line.hasPrefix("/") || line.contains(".") {
            out.append(Variant(url: line, bandwidth: bandwidth))
            bandwidth = 0
        }
    }
    return out
}

func firstSegmentLine(_ text: String) -> String? {
    for raw in text.components(separatedBy: .newlines) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("#") { continue }
        return line
    }
    return nil
}

func resolveURL(_ base: String, _ rel: String) -> String? {
    if rel.lowercased().hasPrefix("http://") || rel.lowercased().hasPrefix("https://") { return rel }
    guard let baseURL = URL(string: base) else { return nil }
    return URL(string: rel, relativeTo: baseURL)?.absoluteURL.absoluteString
}

func ffprobeInfo(_ url: String, binary: String) -> (height: Int?, codec: String?) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: binary)
    p.arguments = ["-v", "error", "-rw_timeout", "4000000", "-select_streams", "v:0",
                   "-show_entries", "stream=codec_name,width,height", "-of", "csv=p=0", url]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return (nil, nil) }
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { p.waitUntilExit(); done.signal() }
    if done.wait(timeout: .now() + 4.0) == .timedOut {
        p.terminate()
        _ = done.wait(timeout: .now() + 1.0)
        return (nil, nil)
    }
    let d = pipe.fileHandleForReading.readDataToEndOfFile()
    let s = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let parts = s.split(separator: ",")
    if parts.count >= 3, let h = Int(parts[2].trimmingCharacters(in: .whitespaces)) {
        return (h, parts[0].trimmingCharacters(in: .whitespaces))
    }
    return (nil, nil)
}

func validate(_ raw: String, timeout: Double) -> ProbeResult {
    let initial = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let u = URL(string: initial), let scheme = u.scheme?.lowercased(),
          scheme == "http" || scheme == "https" else {
        return ProbeResult(ok: false, ms: 0, height: nil, codec: nil)
    }
    var current = initial
    var lastMs = 0
    for _ in 0..<3 {
        let r = curlFetch(current, timeout: timeout, range: "0-65535")
        lastMs = r.ms
        guard r.code == 200 || r.code == 206, r.bytes > 0 else {
            return ProbeResult(ok: false, ms: lastMs, height: nil, codec: nil)
        }
        let body = r.text
        let base = r.finalURL.isEmpty ? current : r.finalURL
        if body.contains("#EXTM3U") {
            if body.contains("#EXT-X-STREAM-INF") {
                let variants = parseVariants(body)
                guard let pick = variants.max(by: { $0.bandwidth < $1.bandwidth }) ?? variants.first,
                      let next = resolveURL(base, pick.url) else {
                    return ProbeResult(ok: false, ms: lastMs, height: nil, codec: nil)
                }
                current = next
                continue
            }
            guard let seg = firstSegmentLine(body), let segURL = resolveURL(base, seg) else {
                return ProbeResult(ok: false, ms: lastMs, height: nil, codec: nil)
            }
            let sr = curlFetch(segURL, timeout: timeout, range: "0-8191")
            guard sr.code == 200 || sr.code == 206, sr.bytes > 0, sr.looksBinary else {
                return ProbeResult(ok: false, ms: lastMs, height: nil, codec: nil)
            }
            return ProbeResult(ok: true, ms: lastMs, height: nil, codec: nil)
        } else {
            // 不是 m3u8：只有真的二进制流才算可用（否则多半是"不在服务区"之类的文本提示）
            if r.looksBinary {
                return ProbeResult(ok: true, ms: lastMs, height: nil, codec: nil)
            }
            return ProbeResult(ok: false, ms: lastMs, height: nil, codec: nil)
        }
    }
    return ProbeResult(ok: false, ms: lastMs, height: nil, codec: nil)
}

// MARK: - 主流程：update

func runUpdate(args: [String]) {
    var concurrency = 64
    var timeout = 4.0
    var keep = 3
    var useFFprobe = true
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--concurrency":
            if i + 1 < args.count, let v = Int(args[i + 1]) { concurrency = max(4, min(256, v)); i += 1 }
        case "--timeout":
            if i + 1 < args.count, let v = Double(args[i + 1]) { timeout = max(1.0, min(15.0, v)); i += 1 }
        case "--keep":
            if i + 1 < args.count, let v = Int(args[i + 1]) { keep = max(1, min(6, v)); i += 1 }
        case "--no-ffprobe":
            useFFprobe = false
        default: break
        }
        i += 1
    }
    let started = Date()
    var allSources = loadSourcesFile().sources
    let enabledIndices = allSources.indices.filter { allSources[$0].enabled ?? true }
    emit("SOURCES \(enabledIndices.count)")

    var accum: [String: (group: String, logo: String?, urls: [String], origins: [String: String])] = [:]
    /// legacy-live.m3u8（用户手动验证过的旧列表）里的 URL 优先保留，排序放在自动源之前
    var legacyURLs = Set<String>()
    var order: [String] = []
    var fetchFailed = Set<String>()
    for (si, srcIdx) in enabledIndices.enumerated() {
        let src = allSources[srcIdx]
        guard let text = fetchSource(src) else {
            fetchFailed.insert(src.url)
            continue
        }
        let entries = parseM3U(text)
        let isLegacySource = src.url.lowercased().contains("legacy-live.m3u8") || src.name.contains("旧版自定义")
        if isLegacySource {
            for e in entries { legacyURLs.insert(e.url) }
        }
        var newCount = 0
        for e in entries {
            guard let key = normalizeChannel(e.name) else { continue }
            // 只保留真正的央视 / 卫视（地方台、港澳台、影视剧、付费频道等一律不进候选）
            guard isWantedChannel(key) else { continue }
            let group = key.contains("卫视") ? "卫视" : "央视"
            if accum[key] == nil {
                accum[key] = (group, e.logo, [], [:])
                order.append(key)
            }
            if accum[key]!.urls.count < 16, !accum[key]!.urls.contains(e.url) {
                accum[key]!.urls.append(e.url)
                accum[key]!.origins[e.url] = src.url
                newCount += 1
            }
            if accum[key]!.logo == nil, let l = e.logo { accum[key]!.logo = l }
        }
        emit("FETCH \(si + 1)/\(enabledIndices.count) \(src.name) entries=\(entries.count) added=\(newCount) channels=\(accum.count)")
    }

    // 拉平候选
    struct Cand { let key: String; let url: String; let sourceURL: String }
    var cands: [Cand] = []
    for key in order {
        for u in accum[key]!.urls { cands.append(Cand(key: key, url: u, sourceURL: accum[key]!.origins[u] ?? "")) }
    }
    let total = cands.count
    emit("VALIDATING \(total) candidates channels=\(accum.count) concurrency=\(concurrency) timeout=\(timeout)")

    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var index = 0
        var done = 0
        var okCount = 0
        var results: [String: [(ProbeResult, String)]] = [:]
        /// 每个订阅源验证出的可用频道（按频道 key 去重）
        var sourceHits: [String: Set<String>] = [:]
    }
    let box = Box()
    let group = DispatchGroup()
    let workQ = DispatchQueue(label: "eaves.live.validate", attributes: .concurrent)
    for _ in 0..<min(concurrency, max(1, total)) {
        group.enter()
        workQ.async {
            while true {
                box.lock.lock()
                let idx = box.index
                box.index += 1
                box.lock.unlock()
                if idx >= total { break }
                let c = cands[idx]
                var r = validate(c.url, timeout: timeout)
                box.lock.lock()
                box.done += 1
                let done = box.done
                if r.ok {
                    box.okCount += 1
                    box.results[c.key, default: []].append((r, c.url))
                    if !c.sourceURL.isEmpty {
                        box.sourceHits[c.sourceURL, default: []].insert(c.key)
                    }
                }
                let okCount = box.okCount
                box.lock.unlock()
                if done % 10 == 0 || done == total {
                    emit("PROGRESS \(done)/\(total) ok=\(okCount)")
                }
            }
            group.leave()
        }
    }
    group.wait()

    // 按源统计命中数；连续 2 轮 0 命中的自动源自动停用。
    // 整轮网络都失败（okCount == 0）时不惩罚任何源，避免一次断网把自动源全停掉。
    if box.okCount > 0 {
        let hits = box.sourceHits
        var statsChanged = false
        for i in allSources.indices {
            let u = allSources[i].url
            guard enabledIndices.contains(i) else { continue }
            let h = hits[u]?.count ?? 0
            if fetchFailed.contains(u) || h == 0 {
                let f = (allSources[i].failures ?? 0) + 1
                allSources[i].failures = f
                allSources[i].lastHits = 0
                statsChanged = true
                if allSources[i].auto == true, f >= 2, (allSources[i].enabled ?? true) {
                    allSources[i].enabled = false
                    emit("DISABLED auto source \(allSources[i].name) (0 hits ×\(f))")
                }
            } else if allSources[i].lastHits != h || (allSources[i].failures ?? 0) != 0 {
                allSources[i].lastHits = h
                allSources[i].failures = 0
                statsChanged = true
            }
        }
        if statsChanged {
            var sf = loadSourcesFile()
            sf.sources = allSources
            saveSourcesFile(sf)
        }
    }

    // ffprobe 深测（只测每位频道前列候选；并行池，避免串行拖慢）
    var ffprobeBin: String? = nil
    if useFFprobe, fm.isExecutableFile(atPath: "/opt/homebrew/bin/ffprobe") {
        ffprobeBin = "/opt/homebrew/bin/ffprobe"
    } else if useFFprobe, fm.isExecutableFile(atPath: "/usr/local/bin/ffprobe") {
        ffprobeBin = "/usr/local/bin/ffprobe"
    }
    let ffmapLock = NSLock()
    var ffmap: [String: (height: Int?, codec: String?)] = [:]
    if let fp = ffprobeBin {
        var jobs: [String] = []
        for key in order {
            guard let list = box.results[key] else { continue }
            let sorted = list.sorted { $0.0.ms < $1.0.ms }
            for pair in sorted.prefix(keep + 1) { jobs.append(pair.1) }
        }
        emit("FFPROBE \(jobs.count) finalists")
        let jboxLock = NSLock()
        var jidx = 0
        var jdone = 0
        let fg = DispatchGroup()
        let fq = DispatchQueue(label: "eaves.live.ffprobe", attributes: .concurrent)
        for _ in 0..<min(32, max(1, jobs.count)) {
            fg.enter()
            fq.async {
                while true {
                    jboxLock.lock()
                    let i = jidx
                    jidx += 1
                    jboxLock.unlock()
                    if i >= jobs.count { break }
                    let url = jobs[i]
                    let info = ffprobeInfo(url, binary: fp)
                    ffmapLock.lock()
                    ffmap[url] = info
                    jdone += 1
                    let d = jdone
                    ffmapLock.unlock()
                    if d % 20 == 0 || d == jobs.count { emit("PROGRESS_FFPROBE \(d)/\(jobs.count)") }
                }
                fg.leave()
            }
        }
        fg.wait()
    }

    var channels: [LiveChannelOut] = []
    for key in order {
        guard let raw = box.results[key], !raw.isEmpty else { continue }
        var sorted = raw
        ffmapLock.lock()
        for j in 0..<sorted.count {
            if let info = ffmap[sorted[j].1] {
                sorted[j].0.height = info.height
                sorted[j].0.codec = info.codec
            }
        }
        ffmapLock.unlock()
        sorted.sort { a, b in
            let la = legacyURLs.contains(a.1), lb = legacyURLs.contains(b.1)
            if la != lb { return la }
            let ha = a.0.height ?? 0, hb = b.0.height ?? 0
            if ha != hb { return ha > hb }
            return a.0.ms < b.0.ms
        }
        let kept = sorted.prefix(keep).map { pair -> ChannelSource in
            ChannelSource(url: pair.1, ok: true, ms: pair.0.ms, height: pair.0.height, codec: pair.0.codec)
        }
        let groupName = accum[key]!.group
        channels.append(LiveChannelOut(id: key, name: key, group: groupName, logo: accum[key]!.logo, sources: Array(kept)))
    }
    channels.sort { a, b in
        let ra = groupRank(a.group), rb = groupRank(b.group)
        if ra != rb { return ra < rb }
        return a.name < b.name
    }

    let elapsed = Int(Date().timeIntervalSince(started).rounded())
    // 保护：这一轮一个频道都没验证出来（源站/网络全挂、或源列表临时不可用）时，
    // 不要拿空列表覆盖用户之前还能播的 channels.json。
    if channels.isEmpty, let old = loadChannels(), !old.channels.isEmpty {
        emitErr("WARN update produced 0 channels — keeping existing channels.json (\(old.channels.count) channels)")
        emit("DONE channels=0 okChannels=0 candidates=\(total) elapsed=\(elapsed) kept=\(old.channels.count)")
        exit(2)
    }
    let out = ChannelsFile(updatedAt: Int(Date().timeIntervalSince1970), elapsedSec: elapsed,
                           totalCandidates: total, channels: channels)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    if let d = try? enc.encode(out) {
        try? d.write(to: channelsURL, options: .atomic)
    }
    emit("DONE channels=\(channels.count) okChannels=\(channels.count) candidates=\(total) elapsed=\(elapsed)")
}

// MARK: - 自动发现直播源（discover）

struct CatalogSource: Codable {
    var id: String?
    var name: String
    var url: String
    var weight: Int?
    var note: String?
}
struct CatalogDiscovery: Codable {
    var repoUpdatedWithinDays: Int?
    var maxRepos: Int?
    var maxCandidates: Int?
}
struct CatalogFile: Codable {
    var version: Int?
    var updatedAt: Int?
    var sources: [CatalogSource]?
    var discovery: CatalogDiscovery?
}
struct GHRepo: Codable {
    var full_name: String
    var default_branch: String?
    var description: String?
    var pushed_at: String?
}
struct GHSearch: Codable { var items: [GHRepo]? }
struct GHContent: Codable {
    var name: String
    var download_url: String?
    var type: String?
    var size: Int?
}

func extractM3UURLs(from text: String) -> [String] {
    guard let re = try? NSRegularExpression(pattern: #"(?i)https?://[^\s"<>)\]]+\.m3u8?"#) else { return [] }
    let ns = text as NSString
    var out: [String] = []
    for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        var u = ns.substring(with: m.range)
        u = u.trimmingCharacters(in: CharacterSet(charactersIn: ".,;；。" ))
        if u.lowercased().hasPrefix("http://") || u.lowercased().hasPrefix("https://") {
            if !out.contains(u) { out.append(u) }
        }
    }
    return out
}

func ghFileScore(_ name: String) -> Int {
    let n = name.lowercased()
    var score = 0
    if n.contains("all") { score += 4 }
    if n.contains("cn") { score += 3 }
    if n.contains("cctv") { score += 3 }
    if n.contains("live") { score += 2 }
    if n.contains("tv") { score += 1 }
    if n.contains("iptv") { score += 1 }
    if n.contains("ipv6") { score -= 2 }
    return score
}

func runDiscover(args: [String]) {
    var maxSources = 4
    var fetchTimeout = 8.0
    var catalogOnly = false
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--max-sources":
            if i + 1 < args.count, let v = Int(args[i + 1]) { maxSources = max(1, min(12, v)); i += 1 }
        case "--timeout":
            if i + 1 < args.count, let v = Double(args[i + 1]) { fetchTimeout = max(2.0, min(30.0, v)); i += 1 }
        case "--catalog-only":
            catalogOnly = true
        default: break
        }
        i += 1
    }

    let started = Date()
    let now = Int(Date().timeIntervalSince1970)
    let catalogURLStr = ProcessInfo.processInfo.environment["EAVES_LIVE_CATALOG_URL"]
        .flatMap { $0.isEmpty ? nil : $0 }
        ?? "https://zlizpro.github.io/eaves-sparrow/live-catalog.json"

    var sf = loadSourcesFile()
    let ignored = Set((sf.ignoredUrls ?? []).map(normalizeSourceURL))
    var existing = Set(sf.sources.map { normalizeSourceURL($0.url) })
    var added = 0
    var skipped = 0
    var maxRepos = 6
    var maxCandidates = 4
    var acceptedURLSets: [Set<String>] = []

    // 1) 官方精选源目录
    emit("DISCOVER catalog fetching")
    let cr = curlFetch(catalogURLStr, timeout: 12, range: nil)
    if cr.code == 200 || (cr.code == 0 && cr.bytes > 0),
       let data = cr.text.data(using: .utf8),
       let cat = try? JSONDecoder().decode(CatalogFile.self, from: data) {
        let list = (cat.sources ?? []).sorted { ($0.weight ?? 0) > ($1.weight ?? 0) }
        emit("DISCOVER catalog sources=\(list.count)")
        maxRepos = max(1, min(12, cat.discovery?.maxRepos ?? 6))
        maxCandidates = max(1, min(12, cat.discovery?.maxCandidates ?? 4))
        for cs in list {
            let u = cs.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard u.lowercased().hasPrefix("http://") || u.lowercased().hasPrefix("https://") else { skipped += 1; continue }
            let norm = normalizeSourceURL(u)
            if ignored.contains(norm) { skipped += 1; continue }
            if let idx = sf.sources.firstIndex(where: { normalizeSourceURL($0.url) == norm }) {
                // 已在列表里：只补官方目录标记（保留用户开关/自定义信息）
                if sf.sources[idx].autoKind == nil { sf.sources[idx].autoKind = "catalog" }
                continue
            }
            if added >= min(maxSources, maxCandidates) { skipped += 1; continue }
            sf.sources.append(SourceEntry(name: cs.name, url: u, enabled: true,
                                          auto: true, autoKind: "catalog", discoveredAt: now,
                                          lastHits: nil, failures: 0))
            existing.insert(norm)
            added += 1
            emit("DISCOVER catalog added \(cs.name)")
        }
    } else {
        emitErr("WARN catalog fetch failed code=\(cr.code)")
    }

    // 2) GitHub 公开仓库搜索（轻量：1 次搜索 + 每仓库 1 次目录接口，失败静默跳过）
    //    EAVES_LIVE_NO_GITHUB=1 可关闭（测试/离线/用户只想用官方目录时）
    if !catalogOnly && ProcessInfo.processInfo.environment["EAVES_LIVE_NO_GITHUB"] != "1" {
        let days = 30
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "UTC")
        df.dateFormat = "yyyy-MM-dd"
        let since = df.string(from: Date().addingTimeInterval(-Double(days) * 86400))
        let rawQ = "直播源 m3u pushed:>\(since)"
        let q = rawQ.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? rawQ
        let searchURL = "https://api.github.com/search/repositories?q=\(q)&sort=updated&order=desc&per_page=\(maxRepos)"
        let sr = curlFetch(searchURL, timeout: 15, range: nil)
        var repos: [GHRepo] = []
        if sr.code == 200, let data = sr.text.data(using: .utf8),
           let res = try? JSONDecoder().decode(GHSearch.self, from: data) {
            repos = Array((res.items ?? []).prefix(maxRepos))
            emit("DISCOVER github repos=\(repos.count)")
        } else {
            emitErr("WARN github search failed code=\(sr.code)")
        }

        for (ri, repo) in repos.enumerated() {
            if added >= min(maxSources, maxCandidates) { break }
            let short = repo.full_name.split(separator: "/").last.map(String.init) ?? repo.full_name
            emit("DISCOVER github \(ri + 1)/\(repos.count) \(repo.full_name)")
            let branch = repo.default_branch ?? "main"
            let branchEnc = branch.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? branch
            var candidates: [(name: String, url: String)] = []

            // 仓库根目录里的 m3u/m3u8 文件
            let contentsURL = "https://api.github.com/repos/\(repo.full_name)/contents?ref=\(branchEnc)"
            let fr = curlFetch(contentsURL, timeout: 10, range: nil)
            if fr.code == 200, let data = fr.text.data(using: .utf8),
               let arr = try? JSONDecoder().decode([GHContent].self, from: data) {
                let files = arr.filter { c in
                    (c.type ?? "file") == "file" &&
                    (c.download_url?.isEmpty == false) &&
                    (c.size ?? 0) <= 6_000_000 &&
                    { let n = c.name.lowercased(); return n.hasSuffix(".m3u") || n.hasSuffix(".m3u8") }()
                }.sorted { ghFileScore($0.name) > ghFileScore($1.name) }
                for f in files.prefix(1) {
                    guard let du = f.download_url else { continue }
                    let stem = (f.name as NSString).deletingPathExtension
                    candidates.append((name: "\(short) · \(stem)", url: du))
                }
            }
            // 没有列表文件时，从 README 里找订阅链接（最多 3 条）
            if candidates.isEmpty {
                let readme = curlFetch("https://raw.githubusercontent.com/\(repo.full_name)/\(branchEnc)/README.md", timeout: 10, range: nil)
                if readme.code == 200 {
                    for (ci, u) in extractM3UURLs(from: readme.text).prefix(2).enumerated() {
                        candidates.append((name: "\(short) · README \(ci + 1)", url: u))
                    }
                }
            }

            var acceptedThisRepo = 0
            for cand in candidates {
                if added >= min(maxSources, maxCandidates) { break }
                if acceptedThisRepo >= 2 { break }   // 每个仓库最多收 2 个源
                let norm = normalizeSourceURL(cand.url)
                if existing.contains(norm) || ignored.contains(norm) { skipped += 1; continue }
                // IPv6-only 直播源在多数网络不可播，直接跳过
                if cand.url.lowercased().contains("ipv6") { skipped += 1; continue }
                let pr = curlFetch(cand.url, timeout: fetchTimeout, range: nil)
                guard pr.code == 200, pr.bytes > 0 else { skipped += 1; continue }
                let entries = parseM3U(pr.text)
                // 只认能提供央视/卫视的源：至少 3 个目标频道；否则对用户没价值
                let wanted = entries.filter { e in
                    guard let k = normalizeChannel(e.name) else { return false }
                    return isWantedChannel(k)
                }
                guard wanted.count >= 3 else { skipped += 1; continue }
                // 同内容去重：与已接受源的频道 URL 集合重合 ≥90% 视为重复（比如同一文件的多个镜像）
                let urlSet = Set(entries.map { normalizeSourceURL($0.url) })
                let duplicate = acceptedURLSets.contains { old in
                    let base = min(old.count, urlSet.count)
                    guard base > 0 else { return false }
                    return Double(old.intersection(urlSet).count) / Double(base) >= 0.9
                }
                if duplicate { skipped += 1; continue }
                acceptedURLSets.append(urlSet)
                sf.sources.append(SourceEntry(name: cand.name, url: cand.url, enabled: true,
                                              auto: true, autoKind: "discover", discoveredAt: now,
                                              lastHits: nil, failures: 0))
                existing.insert(norm)
                added += 1
                acceptedThisRepo += 1
                emit("DISCOVER github added \(cand.name) entries=\(entries.count) wanted=\(wanted.count)")
            }
        }
    }

    sf.lastDiscoverAt = now
    sf.lastDiscoverAdded = added
    sf.lastDiscoverSkipped = skipped
    saveSourcesFile(sf)
    let elapsed = Int(Date().timeIntervalSince(started).rounded())
    emit("DISCOVER_RESULT added=\(added) skipped=\(skipped) sources=\(sf.sources.count) elapsed=\(elapsed)")
}

// MARK: - 其它子命令

func loadChannels() -> ChannelsFile? {
    guard let d = try? Data(contentsOf: channelsURL) else { return nil }
    return try? JSONDecoder().decode(ChannelsFile.self, from: d)
}

func printJSON<T: Encodable>(_ v: T) {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    if let d = try? enc.encode(v), let s = String(data: d, encoding: .utf8) { emit(s) }
}

var argv = Array(CommandLine.arguments.dropFirst())
let cmd = argv.isEmpty ? "update" : argv.removeFirst()

switch cmd {
case "update":
    runUpdate(args: argv)
case "list":
    var wantGroup: String? = nil
    var jsonOut = false
    var i = 0
    while i < argv.count {
        if argv[i] == "--group", i + 1 < argv.count { wantGroup = argv[i + 1]; i += 1 }
        if argv[i] == "--json" { jsonOut = true }
        i += 1
    }
    guard let f = loadChannels() else { emitErr("还没有 channels.json，先跑 update"); exit(1) }
    let list = f.channels.filter { wantGroup == nil || $0.group == wantGroup }
    if jsonOut {
        printJSON(list)
    } else {
        for c in list {
            emit("[\(c.group)] \(c.name) (\(c.sources.count) 路)")
            for s in c.sources {
                let h = s.height.map { "\($0)p" } ?? "-"
                emit("    \(s.url.prefix(110))  \(h)  \(s.ms)ms")
            }
        }
        emit("共 \(list.count) 频道（更新于 \(Date(timeIntervalSince1970: TimeInterval(f.updatedAt)))）")
    }
case "verify":
    var jsonOut = false
    var urls: [String] = []
    for a in argv {
        if a == "--json" { jsonOut = true } else { urls.append(a) }
    }
    guard !urls.isEmpty else { emitErr("用法: eaves-live verify <url> [...]"); exit(1) }
    var results: [[String: Any]] = []
    for u in urls {
        let t0 = Date()
        var r = validate(u, timeout: 6)
        if r.ok, let fp = (fm.isExecutableFile(atPath: "/opt/homebrew/bin/ffprobe") ? "/opt/homebrew/bin/ffprobe" : nil) {
            let info = ffprobeInfo(u, binary: fp)
            r.height = info.height; r.codec = info.codec
        }
        let ms = Int((Date().timeIntervalSince(t0) * 1000).rounded())
        results.append(["url": u, "ok": r.ok, "ms": ms, "height": r.height ?? 0, "codec": r.codec ?? ""])
    }
    if jsonOut {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let d = try? JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .withoutEscapingSlashes]),
           let s = String(data: d, encoding: .utf8) { emit(s) }
    } else {
        for r in results {
            emit("\(r["ok"] as? Bool == true ? "OK  " : "FAIL")  \(r["height"] ?? 0)p \(r["codec"] ?? "")  \(r["ms"] ?? 0)ms  \(r["url"] ?? "")")
        }
    }
case "sources":
    printJSON(loadSourcesFile())
case "discover":
    runDiscover(args: argv)
default:
    emitErr("用法: eaves-live [update|list|verify <url>|sources|discover]")
    exit(2)
}
