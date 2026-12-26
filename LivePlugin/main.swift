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
}
struct SourcesFile: Codable {
    var sources: [SourceEntry]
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

func loadSources() -> [SourceEntry] {
    if let d = try? Data(contentsOf: sourcesURL),
       let f = try? JSONDecoder().decode(SourcesFile.self, from: d), !f.sources.isEmpty {
        return f.sources
    }
    let f = SourcesFile(sources: defaultSources)
    saveSources(f.sources)
    return f.sources
}

func saveSources(_ sources: [SourceEntry]) {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    if let d = try? enc.encode(SourcesFile(sources: sources)) {
        try? d.write(to: sourcesURL, options: .atomic)
    }
}

// MARK: - 抓取（curl 子进程，统一超时；返回状态码 / 耗时 / 前若干字节）

struct FetchResult {
    let code: Int
    let ms: Int
    let bytes: Int
    let text: String
    let looksBinary: Bool
}

func curlFetch(_ url: String, timeout: Double, range: String?) -> FetchResult {
    let tmp = NSTemporaryDirectory() + "eaves-live-\(UUID().uuidString).tmp"
    defer { try? fm.removeItem(atPath: tmp) }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    var args = [
        "-sS", "-L", "--max-time", String(format: "%.1f", timeout),
        "-A", "Lavf/61.7.100",
        "-o", tmp, "-w", "%{http_code} %{time_total}",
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
    let data = (try? Data(contentsOf: URL(fileURLWithPath: tmp))) ?? Data()
    let text = String(decoding: data.prefix(262144), as: UTF8.self)
    // 二进制判断（前 2KB 里出现控制字符的比例）：用来识别"地理限制/错误提示"这类文本假流
    let head = data.prefix(2048)
    var ctrl = 0
    for b in head where b < 0x09 || (b > 0x0D && b < 0x20) { ctrl += 1 }
    let looksBinary = !head.isEmpty && Double(ctrl) / Double(head.count) > 0.02
    return FetchResult(code: code, ms: ms, bytes: data.count, text: text, looksBinary: looksBinary)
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
        if body.contains("#EXTM3U") {
            if body.contains("#EXT-X-STREAM-INF") {
                let variants = parseVariants(body)
                guard let pick = variants.max(by: { $0.bandwidth < $1.bandwidth }) ?? variants.first,
                      let next = resolveURL(current, pick.url) else {
                    return ProbeResult(ok: false, ms: lastMs, height: nil, codec: nil)
                }
                current = next
                continue
            }
            guard let seg = firstSegmentLine(body), let segURL = resolveURL(current, seg) else {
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
    let sources = loadSources().filter { $0.enabled ?? true }
    emit("SOURCES \(sources.count)")

    var accum: [String: (group: String, logo: String?, urls: [String])] = [:]
    var order: [String] = []
    for (si, src) in sources.enumerated() {
        guard let text = fetchSource(src) else { continue }
        let entries = parseM3U(text)
        var newCount = 0
        for e in entries {
            guard let key = normalizeChannel(e.name) else { continue }
            let group = classifyGroup(key, hint: e.group)
            if accum[key] == nil {
                accum[key] = (group, e.logo, [])
                order.append(key)
            }
            if accum[key]!.urls.count < 16, !accum[key]!.urls.contains(e.url) {
                accum[key]!.urls.append(e.url)
                newCount += 1
            }
            if accum[key]!.logo == nil, let l = e.logo { accum[key]!.logo = l }
        }
        emit("FETCH \(si + 1)/\(sources.count) \(src.name) entries=\(entries.count) added=\(newCount) channels=\(accum.count)")
    }

    // 拉平候选
    struct Cand { let key: String; let url: String }
    var cands: [Cand] = []
    for key in order {
        for u in accum[key]!.urls { cands.append(Cand(key: key, url: u)) }
    }
    let total = cands.count
    emit("VALIDATING \(total) candidates channels=\(accum.count) concurrency=\(concurrency) timeout=\(timeout)")

    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var index = 0
        var done = 0
        var okCount = 0
        var results: [String: [(ProbeResult, String)]] = [:]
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
    printJSON(SourcesFile(sources: loadSources()))
default:
    emitErr("用法: eaves-live [update|list|verify <url>|sources]")
    exit(2)
}
