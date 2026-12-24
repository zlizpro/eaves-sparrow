//
//  LyricsManager.swift
//  eavesparrow
//
//  歌词数据层：本地 LRC 目录 → 磁盘/内存缓存 → LyricsKit 多 provider → lrclib.net 兜底
//

import Combine
import CryptoKit
import Defaults
import Foundation
import LyricsCore
import LyricsService

@MainActor
final class LyricsManager: ObservableObject {
    static let shared = LyricsManager()

    /// 当前歌词（LyricsKit 解析后的 LRC：lines 含 position 时间轴）
    @Published private(set) var lyrics: Lyrics?
    /// 是否正在搜索
    @Published private(set) var isLoading = false
    /// 当前歌词来源：local / cache / netease / qq / kugou / lrclib
    @Published private(set) var source = ""

    /// 手动搜索候选（设置 → 歌词 → 手动搜索）
    @Published private(set) var searchResults: [Candidate] = []
    /// 手动搜索是否进行中（provider 窗口期内为 true）
    @Published private(set) var isSearchingCandidates = false
    private var candidatesSearchToken = 0
    /// 注音补生成后自增（让 SwiftUI 重绘）
    @Published private(set) var furiganaRevision = 0

    /// 打开「日文注音」开关时给当前歌词补生成注音（只补缺的）
    func ensureFurigana() {
        guard let lrc = lyrics,
              lrc.lines.contains(where: { $0.attachments.furigana == nil }) else { return }
        lrc.generateFurigana()
        furiganaRevision += 1
    }

    struct Candidate: Identifiable {
        let id = UUID()
        let lyrics: Lyrics
        let source: String
    }

    private var candidatesCancellables = Set<AnyCancellable>()

    private var cancellables = Set<AnyCancellable>()
    private var generation = 0
    private var currentKey = ""
    private var lastTitle = ""
    private var lastArtist = ""
    private var lastDuration: TimeInterval = 0
    private var cache: [String: Lyrics] = [:]
    private var cacheOrder: [String] = []
    private let cacheLimit = 100
    private let providerTimeout: TimeInterval = 2.5

    private init() {}

    // MARK: - 查询

    /// 切歌 / 停播时清空
    func reset() {
        generation += 1
        cancellables.removeAll()
        isLoading = false
        lyrics = nil
        source = ""
        currentKey = ""
    }

    /// 按歌曲信息搜索歌词：本地 LRC → 磁盘缓存 → providers → lrclib 兜底
    func search(title: String, artist: String, duration: TimeInterval) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { reset(); return }

        let key = "\(t.lowercased())|\(a.lowercased())|\(Int(duration.rounded()))"
        if key == currentKey { return }
        currentKey = key
        lastTitle = t
        lastArtist = a
        lastDuration = duration
        let hasWrong = Self.hasWrongLyrics(key: key)

        // 内存缓存
        if let cached = cache[key] {
            lyrics = cached
            source = "cache"
            isLoading = false
            return
        }

        generation += 1
        let gen = generation
        cancellables.removeAll()
        lyrics = nil
        source = ""
        isLoading = true

        // 本地 LRC 目录（优先）——该歌有被标错的来源时跳过本地/缓存，直接重搜在线
        if !hasWrong {
            if let local = Self.localLyrics(title: t) {
                finish(local, source: "local", key: key)
                return
            }

            // 磁盘缓存
            if let disk = Self.diskCacheLyrics(key: key) {
                finish(disk, source: "cache", key: key)
                return
            }
        }

        // providers
        let providers = activeProviders()
        #if DEBUG
        NSLog("[lyrics] search q=%@ providers=%@ lrclib=%d", t, providers.map { $0.name }.joined(separator: ","), Defaults[.lyricsUseLRCLIB] ? 1 : 0)
        #endif
        if providers.isEmpty && !Defaults[.lyricsUseLRCLIB] {
            isLoading = false
            return
        }

        let request = LyricsSearchRequest(searchTerm: .info(title: t, artist: a), duration: duration, limit: 10)
        var candidates: [(lyrics: Lyrics, source: String)] = []

        for (name, provider) in providers {
            provider.lyricsPublisher(request: request)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] lrc in
                    guard let self, self.generation == gen else { return }
                    guard !Self.isWrong(key: key, source: name) else { return }
                    candidates.append((lrc, name))
                }
                .store(in: &cancellables)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + providerTimeout) { [weak self] in
            guard let self, self.generation == gen else { return }
            #if DEBUG
            NSLog("[lyrics] timeout candidates=%d", candidates.count)
            #endif
            if let best = Self.pickBest(candidates) {
                self.finish(best.lyrics, source: best.source, key: key)
            } else if Defaults[.lyricsUseLRCLIB] {
                self.fetchLRCLIB(title: t, artist: a, duration: duration, gen: gen, key: key)
            } else {
                self.isLoading = false
            }
        }
    }

    /// 仅供 DEBUG 探针：跳过 providers 直接走 lrclib 路径
    func searchLRCLIBOnly(title: String, artist: String, duration: TimeInterval) {
        generation += 1
        let gen = generation
        cancellables.removeAll()
        lyrics = nil
        source = ""
        isLoading = true
        currentKey = "\(title.lowercased())|\(artist.lowercased())|\(Int(duration.rounded()))"
        fetchLRCLIB(title: title, artist: artist, duration: duration, gen: gen, key: currentKey)
    }

    // MARK: - 手动搜索（设置页）

    func searchCandidates(title: String, artist: String, duration: TimeInterval) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        candidatesCancellables.removeAll()
        searchResults = []
        guard !t.isEmpty else { return }
        candidatesSearchToken += 1
        let token = candidatesSearchToken
        isSearchingCandidates = true
        let request = LyricsSearchRequest(searchTerm: .info(title: t, artist: a), duration: duration, limit: 10)
        var collected: [Candidate] = []
        var seen = Set<String>()
        for (name, provider) in activeProviders() {
            provider.lyricsPublisher(request: request)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] lrc in
                    guard let self else { return }
                    if Defaults[.lyricsStrictSearch] && !lrc.isMatched() { return }
                    let ck = "\(lrc.idTags[.title] ?? "")|\(lrc.idTags[.artist] ?? "")|\(lrc.lines.count)"
                    if seen.insert(ck).inserted {
                        collected.append(Candidate(lyrics: lrc, source: name))
                        self.searchResults = Self.sortedCandidates(collected)
                    }
                }
                .store(in: &candidatesCancellables)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + providerTimeout + 1.0) { [weak self] in
            guard let self, self.candidatesSearchToken == token else { return }
            self.isSearchingCandidates = false
        }
    }

    /// 手动选用某个候选（写入当前歌缓存并设为当前歌词）
    func apply(_ candidate: Candidate) {
        generation += 1
        cancellables.removeAll()
        let key = currentKey.isEmpty
            ? "manual|\(candidate.lyrics.idTags[.title] ?? "")|\(candidate.lyrics.idTags[.artist] ?? "")"
            : currentKey
        finish(candidate.lyrics, source: candidate.source, key: key)
    }

    // MARK: - 标记为错误的歌词 / 导入本地 LRC

    nonisolated static func isWrong(key: String, source: String) -> Bool {
        Defaults[.lyricsWrongLyricsKeys].contains("\(key)|\(source)")
    }

    nonisolated static func hasWrongLyrics(key: String) -> Bool {
        let prefix = key + "|"
        return Defaults[.lyricsWrongLyricsKeys].contains { $0.hasPrefix(prefix) }
    }

    /// 标记当前歌词为错误：记下 (歌|来源)，清缓存并强制重搜（跳过该来源）。
    func markCurrentWrong() {
        let key = currentKey
        guard !key.isEmpty, !source.isEmpty else { return }
        let sig = "\(key)|\(source)"
        var list = Defaults[.lyricsWrongLyricsKeys]
        if !list.contains(sig) {
            list.append(sig)
            Defaults[.lyricsWrongLyricsKeys] = list
        }
        cache.removeValue(forKey: key)
        cacheOrder.removeAll { $0 == key }
        try? FileManager.default.removeItem(at: Self.diskCacheURL(for: key))
        let t = lastTitle, a = lastArtist, d = lastDuration
        currentKey = ""
        lyrics = nil
        if !t.isEmpty { search(title: t, artist: a, duration: d) }
    }

    /// 导入外部 .lrc/.lrcx 文件并设为当前歌词（不写缓存）
    @discardableResult
    func importLRC(from url: URL) -> Bool {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return false }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .init(rawValue: 0x80000632)) // GB18030
        guard let text, let lrc = Lyrics(text) else { return false }
        generation += 1
        cancellables.removeAll()
        lyrics = lrc
        source = "file"
        isLoading = false
        return true
    }

    private static func sortedCandidates(_ list: [Candidate]) -> [Candidate] {
        list.sorted { a, b in
            let am = a.lyrics.isMatched()
            let bm = b.lyrics.isMatched()
            if am != bm { return am }
            if Defaults[.lyricsPreferBilingual] {
                let at = a.lyrics.lines.contains { !($0.attachments.translation() ?? "").isEmpty }
                let bt = b.lyrics.lines.contains { !($0.attachments.translation() ?? "").isEmpty }
                if at != bt { return at }
            }
            let aq = a.lyrics.quality.isNaN ? 0 : a.lyrics.quality
            let bq = b.lyrics.quality.isNaN ? 0 : b.lyrics.quality
            return aq > bq
        }
    }

    private func finish(_ lrc: Lyrics, source src: String, key: String) {
        cache[key] = lrc
        cacheOrder.append(key)
        if cacheOrder.count > cacheLimit {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
        Self.writeDiskCache(key: key, lyrics: lrc)
        Self.pruneDiskCache()
        // 注音生成有成本（日文 57 行 ~77ms、中文 ~12ms，实测），默认只在开了「日文注音」时做；
        // 之后打开开关由 DesktopLyricsHostView.onChange 调 ensureFurigana() 补生成。
        if Defaults[.lyricsDesktopFurigana] {
            lrc.generateFurigana()
        }
        lyrics = lrc
        source = src
        isLoading = false
        LyricsExporter.autoRunAfterLyricsLoaded()
        #if DEBUG
        let trCount = lrc.lines.filter { ($0.attachments.translation() ?? "").isEmpty == false }.count
        NSLog("[lyrics] loaded source=%@ lines=%d withTranslation=%d", src, lrc.lines.count, trCount)
        #endif
    }

    // MARK: - provider 选择

    private func activeProviders() -> [(name: String, provider: LyricsProvider)] {
        var list: [(name: String, provider: LyricsProvider)] = []
        if Defaults[.lyricsUseNetease] { list.append(("netease", LyricsProviders.NetEase())) }
        if Defaults[.lyricsUseQQ] { list.append(("qq", LyricsProviders.QQMusic())) }
        if Defaults[.lyricsUseKugou] { list.append(("kugou", LyricsProviders.Kugou())) }
        if Defaults[.lyricsUseGecimi] { list.append(("gecimi", LyricsProviders.Gecimi())) }
        #if canImport(Darwin)
        if Defaults[.lyricsUseSyair] { list.append(("syair", LyricsProviders.Syair())) }
        #endif
        if Defaults[.lyricsUseKuwo] { list.append(("kuwo", KuwoProvider())) }
        return list
    }

    /// 选歌：优先「歌名+歌手都匹配」(isMatched) 的候选，其次 quality ≥ 0.65（NaN 记 0）
    /// 若设置了首选来源（非 auto），先只看该来源，没有再回落到全部
    private static func pickBest(_ candidates: [(lyrics: Lyrics, source: String)]) -> (lyrics: Lyrics, source: String)? {
        func score(_ c: (lyrics: Lyrics, source: String)) -> Double {
            let v = c.lyrics.quality
            return v.isNaN ? 0 : v
        }
        let preferred = Defaults[.lyricsPreferredProvider]
        var groups: [[(lyrics: Lyrics, source: String)]] = []
        if preferred != "auto" {
            groups.append(candidates.filter { $0.source == preferred })
        }
        groups.append(candidates)

        let strict = Defaults[.lyricsStrictSearch]
        let preferBilingual = Defaults[.lyricsPreferBilingual]
        func hasTranslation(_ l: Lyrics) -> Bool {
            l.lines.contains { !($0.attachments.translation() ?? "").isEmpty }
        }

        for group in groups where !group.isEmpty {
            let matched = group.filter { $0.lyrics.isMatched() }
            if !matched.isEmpty {
                if preferBilingual,
                   let best = matched.filter({ hasTranslation($0.lyrics) }).max(by: { score($0) < score($1) }) {
                    return best
                }
                if let best = matched.max(by: { score($0) < score($1) }) { return best }
            }
            if strict { continue }
            if preferBilingual,
               let best = group.filter({ hasTranslation($0.lyrics) }).max(by: { score($0) < score($1) }),
               score(best) >= 0.65 {
                return best
            }
            if let best = group.max(by: { score($0) < score($1) }), score(best) >= 0.65 { return best }
        }
        return nil
    }

    // MARK: - lrclib.net 兜底

    private func fetchLRCLIB(title: String, artist: String, duration: TimeInterval, gen: Int, key: String) {
        guard !Self.isWrong(key: key, source: "lrclib") else { isLoading = false; return }
        Task { [weak self] in
            let lrc = await Self.lrclibLyrics(title: title, artist: artist, duration: duration)
            guard let self, self.generation == gen else { return }
            if let lrc {
                self.finish(lrc, source: "lrclib", key: key)
            } else {
                self.isLoading = false
            }
        }
    }

    private struct LRCLIBItem: Decodable {
        let id: Int
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let syncedLyrics: String?
    }

    /// 查询 lrclib.net 并解析 syncedLyrics（LRC）→ Lyrics
    nonisolated static func lrclibLyrics(title: String, artist: String, duration: TimeInterval) async -> Lyrics? {
        var comps = URLComponents(string: "https://lrclib.net/api/search")
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty { items.append(URLQueryItem(name: "artist_name", value: artist)) }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("EavesSparrow/0.1 (Eaves Sparrow; macOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let list = try? JSONDecoder().decode([LRCLIBItem].self, from: data)
        else { return nil }

        let synced = list.filter { !($0.syncedLyrics ?? "").isEmpty }
        guard !synced.isEmpty else { return nil }

        // 取时长最接近的一条
        let best = synced.min { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }!
        guard let text = best.syncedLyrics, var lrc = Lyrics(text) else { return nil }
        if lrc.idTags[.title] == nil, let tn = best.trackName { lrc.idTags[.title] = tn }
        if lrc.idTags[.artist] == nil, let an = best.artistName { lrc.idTags[.artist] = an }
        return lrc
    }

    // MARK: - 本地 LRC 目录

    nonisolated static func localFolderURL() -> URL? {
        let data = Defaults[.lyricsLocalFolderBookmark]
        let debug = ProcessInfo.processInfo.environment["EAVESSPARROW_LYRICS_DEBUG"] != nil
        if debug { print("[lyrics] bookmark bytes=\(data.count)") }
        guard !data.isEmpty else { return nil }
        var stale = false
        do {
            let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
            if debug { print("[lyrics] resolved=\(url.path) stale=\(stale)") }
            return url
        } catch {
            if debug { print("[lyrics] resolve failed: \(error)") }
            return nil
        }
    }

    /// 把歌名规整成可比较的串：小写、去括号内容、只留字母数字（CJK 算字母）
    nonisolated static func normalizeTitle(_ s: String) -> String {
        var t = s.lowercased()
        for pair in [("(", ")"), ("（", "）"), ("[", "]")] {
            while let r = t.range(of: pair.0), let r2 = t.range(of: pair.1, range: r.upperBound..<t.endIndex) {
                t.removeSubrange(r.lowerBound..<r2.upperBound)
            }
        }
        return t.components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    /// 在本地 LRC 目录里按歌名找 .lrc / .lrcx 文件
    nonisolated static func localLyrics(title: String) -> Lyrics? {
        guard let folder = localFolderURL() else { return nil }
        let started = folder.startAccessingSecurityScopedResource()
        defer { if started { folder.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let debug = ProcessInfo.processInfo.environment["EAVESSPARROW_LYRICS_DEBUG"] != nil
        if debug { print("[lyrics] local folder=\(folder.path) started=\(started)") }
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else {
            if debug { print("[lyrics] cannot list folder") }
            return nil
        }
        if debug { print("[lyrics] names=\(names.prefix(8))") }
        let needle = normalizeTitle(title)
        guard !needle.isEmpty else { return nil }

        let lrcs = names.filter {
            let l = $0.lowercased()
            return l.hasSuffix(".lrc") || l.hasSuffix(".lrcx")
        }
        let stem: (String) -> String = { ($0 as NSString).deletingPathExtension }
        let match = lrcs.first { normalizeTitle(stem($0)) == needle }
            ?? lrcs.first { normalizeTitle(stem($0)).contains(needle) }
        guard let name = match else { return nil }
        let url = folder.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .init(rawValue: 0x80000632)) // GB18030
        guard let text, let lrc = Lyrics(text) else { return nil }
        return lrc
    }

    // MARK: - 磁盘缓存

    nonisolated static var diskCacheDir: URL {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        let dir = support.appendingPathComponent("EavesSparrow", isDirectory: true).appendingPathComponent("Lyrics", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    nonisolated static func diskCacheURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return diskCacheDir.appendingPathComponent("\(digest).lrcx")
    }

    nonisolated static func diskCacheLyrics(key: String) -> Lyrics? {
        let url = diskCacheURL(for: key)
        guard let text = try? String(contentsOf: url, encoding: .utf8), let lrc = Lyrics(text) else { return nil }
        return lrc
    }

    nonisolated static func writeDiskCache(key: String, lyrics: Lyrics) {
        try? lyrics.description.write(to: diskCacheURL(for: key), atomically: true, encoding: .utf8)
    }

    /// 磁盘缓存超过上限时按修改时间删最旧的（默认保留 500 首）
    nonisolated static func pruneDiskCache(maxFiles: Int = 500) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: diskCacheDir.path) else { return }
        let files = names.filter { $0.hasSuffix(".lrcx") }
        guard files.count > maxFiles else { return }
        let fm2 = FileManager.default
        let sorted = files.map { diskCacheDir.appendingPathComponent($0) }.sorted { a, b in
            let da = ((try? fm2.attributesOfItem(atPath: a.path))?[.modificationDate] as? Date) ?? .distantPast
            let db = ((try? fm2.attributesOfItem(atPath: b.path))?[.modificationDate] as? Date) ?? .distantPast
            return da < db
        }
        for u in sorted.prefix(sorted.count - maxFiles) { try? fm.removeItem(at: u) }
    }

    nonisolated static func diskCacheCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: diskCacheDir.path).filter { $0.hasSuffix(".lrcx") }.count) ?? 0
    }

    nonisolated static func clearDiskCache() {
        let dir = diskCacheDir
        if let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for n in names where n.hasSuffix(".lrcx") {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(n))
            }
        }
    }
}
