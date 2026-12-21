//
//  LyricsManager.swift
//  yanque
//
//  歌词数据层：LyricsKit 多 provider（网易云 / QQ / 酷狗）+ lrclib.net 兜底 + 内存缓存
//

import Combine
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
    /// 当前歌词来源：netease / qq / kugou / lrclib / cache
    @Published private(set) var source = ""

    private var cancellables = Set<AnyCancellable>()
    private var generation = 0
    private var currentKey = ""
    private var cache: [String: Lyrics] = [:]
    private var cacheOrder: [String] = []
    private let cacheLimit = 100
    private let providerTimeout: TimeInterval = 2.5

    /// 存活实测（2026-12-21）：netease / qq / kugou 可用；gecimi / syair 已失效（不启用）
    private let providers: [(name: String, provider: LyricsProvider)] = [
        ("netease", LyricsProviders.NetEase()),
        ("qq", LyricsProviders.QQMusic()),
        ("kugou", LyricsProviders.Kugou()),
    ]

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

    /// 按歌曲信息搜索歌词：先 LyricsKit providers，2.5 秒内无结果走 lrclib 兜底
    func search(title: String, artist: String, duration: TimeInterval) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { reset(); return }

        let key = "\(t.lowercased())|\(a.lowercased())|\(Int(duration.rounded()))"
        if key == currentKey { return }
        currentKey = key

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

        let request = LyricsSearchRequest(searchTerm: .info(title: t, artist: a), duration: duration, limit: 10)
        var candidates: [(lyrics: Lyrics, source: String)] = []

        for (name, provider) in providers {
            provider.lyricsPublisher(request: request)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] lrc in
                    guard let self, self.generation == gen else { return }
                    candidates.append((lrc, name))
                }
                .store(in: &cancellables)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + providerTimeout) { [weak self] in
            guard let self, self.generation == gen else { return }
            if let best = Self.pickBest(candidates) {
                self.finish(best.lyrics, source: best.source, key: key)
            } else {
                self.fetchLRCLIB(title: t, artist: a, duration: duration, gen: gen, key: key)
            }
        }
    }

    /// 选歌：优先「歌名+歌手都匹配」(isMatched) 的候选，其次 quality ≥ 0.65（NaN 记 0）
    private static func pickBest(_ candidates: [(lyrics: Lyrics, source: String)]) -> (lyrics: Lyrics, source: String)? {
        func score(_ c: (lyrics: Lyrics, source: String)) -> Double {
            let v = c.lyrics.quality
            return v.isNaN ? 0 : v
        }
        let matched = candidates.filter { $0.lyrics.isMatched() }
        if let best = matched.max(by: { score($0) < score($1) }) { return best }
        if let best = candidates.max(by: { score($0) < score($1) }), score(best) >= 0.65 { return best }
        return nil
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

    private func finish(_ lrc: Lyrics, source src: String, key: String) {
        cache[key] = lrc
        cacheOrder.append(key)
        if cacheOrder.count > cacheLimit {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
        lyrics = lrc
        source = src
        isLoading = false
    }

    // MARK: - lrclib.net 兜底

    private func fetchLRCLIB(title: String, artist: String, duration: TimeInterval, gen: Int, key: String) {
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
        req.setValue("Yanque/0.1 (Eaves Sparrow; macOS)", forHTTPHeaderField: "User-Agent")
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
}
