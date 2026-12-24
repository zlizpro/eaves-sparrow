//
//  GuoDuoService.swift
//  eavesparrow
//
//  GuoDuo TV 协议接收端（果多）：在局域网广播 Bonjour `_guoduo._tcp`，并在现有投屏 HTTP
//  端口上提供 GuoDuo TV 的手机遥控接口（/api/pair/info、/api/pair/bind、/api/status、
//  /api/play、/api/control、/api/remote/*、/api/detail）。果多手机版就能把檐雀当成自己的
//  「果多电视」：发现、绑定、投到电视（同集同秒接着播）、手机当遥控器。
//  取流靠 lvguo-core（LvguoCore.swift），播放/控制复用 DLNACore 的引擎。
//

import Foundation

/// Publishes the `_guoduo._tcp` Bonjour service (NetService needs to run on the main thread).
final class GuoDuoAdvertiser: NSObject, NetServiceDelegate, @unchecked Sendable {
    private var service: NetService?

    func start(name: String, port: UInt16, txt: [String: Data]) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.service?.stop()
            let s = NetService(domain: "local.", type: GuoDuoService.bonjourType,
                               name: name, port: Int32(port))
            s.delegate = self
            s.setTXTRecord(NetService.data(fromTXTRecord: txt))
            s.publish()
            self.service = s
        }
    }

    func stop() {
        DispatchQueue.main.async { [weak self] in
            self?.service?.stop()
            self?.service = nil
        }
    }

    func netServiceDidPublish(_ sender: NetService) {
        Log.shared.info("GuoDuo bonjour published name=\(sender.name) port=\(sender.port)")
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        Log.shared.error("GuoDuo bonjour publish failed: \(errorDict)")
    }
}

actor GuoDuoService {
    static let bonjourType = "_guoduo._tcp."

    /// Paths owned by the GuoDuo protocol (only routed when the service is enabled).
    static func claims(_ path: String) -> Bool {
        switch path {
        case "/api/pair/info", "/api/pair/bind", "/api/status", "/api/play",
             "/api/control", "/api/remote/key", "/api/detail":
            return true
        default:
            return false
        }
    }

    private let tvID: String
    private let tvName: String
    private let dlna: DLNACore
    private let core = LvguoCore()
    private let advertiser = GuoDuoAdvertiser()
    private var token: String
    private var httpPort: UInt16 = 0
    private var started = false

    // ---- current drama (the one handed over from the phone) ----
    private struct Episode {
        let number: Int    // 1-based 集号
        let vid: String
    }
    private var seriesID = ""
    private var seriesTitle = ""
    private var seriesCover = ""
    private var seasonNumber = 0
    private var multiSeason = false
    private var episodes: [Episode] = []
    private var currentIdx = -1
    private var version = 0
    private var mediaURL = ""
    private var lastError = ""
    private let quality = "1080p"

    init(tvID: String, tvName: String, dlna: DLNACore) {
        self.tvID = tvID
        self.tvName = tvName
        self.dlna = dlna
        self.token = Self.loadToken()
    }

    // MARK: - lifecycle

    func start(httpPort: UInt16) {
        self.httpPort = httpPort
        guard !started else { return }
        guard core.start() else {
            Log.shared.error("GuoDuo TV protocol: core unavailable (\(core.lastError))")
            return
        }
        started = true
        let txt: [String: Data] = [
            "id": Data(tvID.utf8),
            "api": Data("1".utf8),
            "app": Data("guoduo-tv".utf8),
        ]
        advertiser.start(name: tvName, port: httpPort, txt: txt)
        Log.shared.info("GuoDuo TV protocol started id=\(tvID) port=\(httpPort) core=\(core.version)")
    }

    func stop() {
        advertiser.stop()
        core.shutdown()
        started = false
        Log.shared.info("GuoDuo TV protocol stopped")
    }

    // MARK: - routing

    func handle(_ req: HTTPRequest) async -> HTTPResponse {
        if req.path == "/api/pair/info" {
            return pairInfo(req)
        }
        if req.path == "/api/pair/bind" && req.method == "POST" {
            return pairBind(req)
        }
        guard authed(req) else {
            return json(["error": "请重新连接这台电脑"], status: 401)
        }
        switch req.path {
        case "/api/status":
            return json(await statusBody())
        case "/api/play":
            return await play(req)
        case "/api/control":
            return await control(req)
        case "/api/remote/key":
            return await remoteKey(req)
        case "/api/detail":
            return detail(req)
        default:
            return json(["error": "not found"], status: 404)
        }
    }

    // MARK: - pairing

    private func pairInfo(_ req: HTTPRequest) -> HTTPResponse {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return json([
            "app": "guoduo-tv",
            "api": 1,
            "id": tvID,
            "name": tvName,
            "model": "檐雀 (Eaves Sparrow)",
            "version": appVersion,
            "port": Int(httpPort),
            "remoteOn": true,
            "needPassword": false,
            "bound": authed(req),
        ])
    }

    private func pairBind(_ req: HTTPRequest) -> HTTPResponse {
        let body = jsonBody(req)
        let device = body["device"] as? String ?? ""
        Log.shared.info("GuoDuo pair/bind from \(req.peerIP) device=\(device)")
        return json(["ok": true, "token": token, "id": tvID, "name": tvName])
    }

    // MARK: - status

    private func statusBody() async -> [String: Any] {
        let st = await dlna.nvaStatus()
        let cur = await dlna.playbackURI()
        let ours = !mediaURL.isEmpty && cur == mediaURL && !seriesID.isEmpty
        let transport = st.transport
        let paused = ours && transport == .pausedPlayback
        let ended = ours && transport == .stopped
        let playing = ours && (transport == .playing || transport == .pausedPlayback || transport == .transitioning)
        let durMs = ours ? Int((st.duration * 1000).rounded()) : 0
        let posMs = ours ? Int((st.position * 1000).rounded()) : 0
        let loading = ours && !ended && durMs <= 0 && lastError.isEmpty
        let epNumber = (currentIdx >= 0 && currentIdx < episodes.count) ? episodes[currentIdx].number : 0
        var obj: [String: Any] = [
            "id": ours ? seriesID : "",
            "title": ours ? seriesTitle : "",
            "cover": ours ? seriesCover : "",
            "episode": epNumber,
            "position": posMs,
            "duration": durMs,
            "paused": paused,
            "playing": playing,
            "loading": loading,
            "ended": ended,
            "version": version,
        ]
        if !lastError.isEmpty { obj["error"] = lastError }
        return obj
    }

    // MARK: - play / control

    /// Fetch a season's detail via the core and become that series. Returns false on failure.
    private func loadDetail(id: String) -> Bool {
        let res = core.call("detail", ["id": id])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any],
              let detail = data["detail"] as? [String: Any] else {
            lastError = res["error"] as? String ?? "获取剧集失败"
            return false
        }
        seriesID = id
        seriesTitle = detail["title"] as? String ?? ""
        if let c = detail["cover"] as? String, !c.isEmpty { seriesCover = c }
        seasonNumber = detail["seasonIndex"] as? Int ?? 0
        multiSeason = detail["multiSeason"] as? Bool ?? false
        episodes = (detail["episodes"] as? [[String: Any]] ?? []).compactMap { e in
            guard let vid = e["vid"] as? String, !vid.isEmpty else { return nil }
            return Episode(number: e["index"] as? Int ?? 0, vid: vid)
        }
        currentIdx = -1
        Log.shared.info("GuoDuo detail id=\(id) title=\(seriesTitle) season=\(seasonNumber) multi=\(multiSeason) episodes=\(episodes.count)")
        return true
    }

    private struct SeasonInfo {
        let id: String
        let title: String
        let cover: String
        let number: Int
    }

    /// The multi-season listing's next season after the current one, if any.
    private func nextSeason() -> SeasonInfo? {
        guard multiSeason, !seriesID.isEmpty else { return nil }
        let res = core.call("seasons", ["id": seriesID])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any],
              let items = data["items"] as? [[String: Any]] else { return nil }
        let later: [SeasonInfo] = items.compactMap { o in
            guard let id = o["id"] as? String, id != seriesID else { return nil }
            let num = o["number"] as? Int ?? 0
            let eps = o["episodes"] as? Int ?? 0
            guard eps > 0, num > seasonNumber else { return nil }
            return SeasonInfo(id: id, title: o["title"] as? String ?? "",
                              cover: o["cover"] as? String ?? "", number: num)
        }
        return later.min { $0.number < $1.number }
    }

    /// Next episode; at the end of a season jump to the next season's first episode
    /// (same behaviour as the GuoDuo TV app). Returns an error message, nil on success.
    private func playNext() async -> String? {
        if currentIdx + 1 < episodes.count {
            return await startEpisode(currentIdx + 1, start: 0) ? nil : (lastError.isEmpty ? "取流失败" : lastError)
        }
        if let next = nextSeason() {
            Log.shared.info("GuoDuo next → season \(next.number) id=\(next.id)")
            if loadDetail(id: next.id) {
                if !next.cover.isEmpty { seriesCover = next.cover }
                return await startEpisode(0, start: 0) ? nil : (lastError.isEmpty ? "取流失败" : lastError)
            }
            return lastError.isEmpty ? "获取下一季失败" : lastError
        }
        return "已经是最后一集"
    }

    /// The multi-season listing's previous season before the current one, if any.
    private func previousSeason() -> SeasonInfo? {
        guard multiSeason, !seriesID.isEmpty else { return nil }
        let res = core.call("seasons", ["id": seriesID])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any],
              let items = data["items"] as? [[String: Any]] else { return nil }
        let earlier: [SeasonInfo] = items.compactMap { o in
            guard let id = o["id"] as? String, id != seriesID else { return nil }
            let num = o["number"] as? Int ?? 0
            let eps = o["episodes"] as? Int ?? 0
            guard eps > 0, num < seasonNumber else { return nil }
            return SeasonInfo(id: id, title: o["title"] as? String ?? "",
                              cover: o["cover"] as? String ?? "", number: num)
        }
        return earlier.max { $0.number < $1.number }
    }

    /// Previous episode; at the first episode of a season jump to the previous season's last episode.
    private func playPrevious() async -> String? {
        if currentIdx > 0 {
            return await startEpisode(currentIdx - 1, start: 0) ? nil : (lastError.isEmpty ? "取流失败" : lastError)
        }
        if let prev = previousSeason() {
            Log.shared.info("GuoDuo previous → season \(prev.number) id=\(prev.id)")
            if loadDetail(id: prev.id) {
                if !prev.cover.isEmpty { seriesCover = prev.cover }
                let last = episodes.count - 1
                guard last >= 0 else { return "上一季没有可播的剧集" }
                return await startEpisode(last, start: 0) ? nil : (lastError.isEmpty ? "取流失败" : lastError)
            }
            return lastError.isEmpty ? "获取上一季失败" : lastError
        }
        return "已经是第一集"
    }

    private func play(_ req: HTTPRequest) async -> HTTPResponse {
        guard req.method == "POST" else { return json(["error": "method"], status: 405) }
        let body = jsonBody(req)
        guard let id = (body["id"] as? String)?.trimmingCharacters(in: .whitespaces), !id.isEmpty else {
            return json(["error": "缺少剧集编号"], status: 400)
        }
        var index = body["index"] as? Int ?? 0
        if index < 0 { index = 0 }
        let cover = body["cover"] as? String ?? ""
        if id != seriesID || episodes.isEmpty {
            seriesID = id
            seriesTitle = ""
            seriesCover = cover
            episodes = []
            currentIdx = -1
            seasonNumber = 0
            multiSeason = false
            lastError = ""
            guard loadDetail(id: id) else {
                let msg = lastError.isEmpty ? "获取剧集失败" : lastError
                return json(["error": msg], status: 502)
            }
            if !cover.isEmpty { seriesCover = cover }
        }
        guard index < episodes.count else {
            return json(["error": "集数超出范围"], status: 400)
        }
        if await startEpisode(index, start: 0) {
            return json(["ok": true])
        }
        return json(["error": lastError.isEmpty ? "取流失败" : lastError], status: 502)
    }

    @discardableResult
    private func startEpisode(_ idx: Int, start: Double) async -> Bool {
        guard idx >= 0, idx < episodes.count else { return false }
        let ep = episodes[idx]
        let res = core.call("play", ["vid": ep.vid, "q": quality])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any],
              let url = data["mediaUrl"] as? String, !url.isEmpty else {
            lastError = res["error"] as? String ?? "取流失败"
            Log.shared.error("GuoDuo play failed vid=\(ep.vid): \(lastError)")
            return false
        }
        lastError = ""
        currentIdx = idx
        mediaURL = url
        version += 1
        let title = seriesTitle.isEmpty ? tvName : "\(seriesTitle) · 第 \(ep.number) 集"
        await dlna.nvaPlay(url: url, title: title, startSeconds: start, speed: 1.0, subtitleVisible: false)
        Log.shared.info("GuoDuo play 第\(ep.number)集 vid=\(ep.vid) url=\(url.prefix(90))")
        return true
    }

    private func control(_ req: HTTPRequest) async -> HTTPResponse {
        guard req.method == "POST" else { return json(["error": "method"], status: 405) }
        let body = jsonBody(req)
        let action = (body["action"] as? String ?? "").lowercased()
        Log.shared.info("GuoDuo control action=\(action) version=\(body["version"] as? Int ?? -1) cur=\(version)")
        if let v = body["version"] as? Int, v != version {
            return json(["error": "已切换剧集，请重新同步"], status: 409)
        }
        let st = await dlna.nvaStatus()
        switch action {
        case "play":
            _ = await dlna.handle(service: "AVTransport", action: "Play", params: [:])
        case "pause":
            _ = await dlna.handle(service: "AVTransport", action: "Pause", params: [:])
        case "toggle":
            let act = st.transport == .pausedPlayback ? "Play" : "Pause"
            _ = await dlna.handle(service: "AVTransport", action: act, params: [:])
        case "stop":
            _ = await dlna.handle(service: "AVTransport", action: "Stop", params: [:])
        case "seek":
            let ms = body["position"] as? Int ?? 0
            await dlna.nvaSeek(seconds: max(0, Double(ms) / 1000))
        case "forward":
            await dlna.nvaSeek(seconds: st.position + 10)
        case "rewind":
            await dlna.nvaSeek(seconds: max(0, st.position - 10))
        case "next":
            if let err = await playNext() {
                Log.shared.info("GuoDuo control next failed: \(err)")
                return json(["error": err], status: 409)
            }
        case "previous":
            if let err = await playPrevious() {
                Log.shared.info("GuoDuo control previous failed: \(err)")
                return json(["error": err], status: 409)
            }
        default:
            break   // menu / home / boost / speed / quality: accepted as no-op
        }
        var out: [String: Any] = ["ok": true]
        out["status"] = await statusBody()
        return json(out)
    }

    private func remoteKey(_ req: HTTPRequest) async -> HTTPResponse {
        guard req.method == "POST" else { return json(["error": "method"], status: 405) }
        let body = jsonBody(req)
        let key = (body["key"] as? String ?? "").lowercased()
        let phase = (body["phase"] as? String ?? "tap").lowercased()
        Log.shared.info("GuoDuo key=\(key) phase=\(phase)")
        // Hold / repeat phases don't trigger actions here (only tap or release).
        if phase == "down" || phase == "repeat" { return json(["ok": true]) }
        let st = await dlna.nvaStatus()
        switch key {
        case "up":
            if let err = await playPrevious() { return json(["error": err], status: 409) }
        case "down":
            if let err = await playNext() { return json(["error": err], status: 409) }
        case "left":
            await dlna.nvaSeek(seconds: max(0, st.position - 10))
        case "right":
            await dlna.nvaSeek(seconds: st.position + 10)
        case "ok", "playpause":
            if st.transport == .playing || st.transport == .pausedPlayback {
                let act = st.transport == .pausedPlayback ? "Play" : "Pause"
                _ = await dlna.handle(service: "AVTransport", action: act, params: [:])
            }
        case "back", "home":
            _ = await dlna.handle(service: "AVTransport", action: "Stop", params: [:])
        case "vol_up":
            _ = await dlna.handle(service: "RenderingControl", action: "SetVolume",
                                  params: ["DesiredVolume": String(min(100, st.volume + 5))])
        case "vol_down":
            _ = await dlna.handle(service: "RenderingControl", action: "SetVolume",
                                  params: ["DesiredVolume": String(max(0, st.volume - 5))])
        case "mute":
            _ = await dlna.handle(service: "RenderingControl", action: "SetMute",
                                  params: ["DesiredMute": st.mute ? "0" : "1"])
        default:
            break   // menu
        }
        return json(["ok": true])
    }

    private func detail(_ req: HTTPRequest) -> HTTPResponse {
        let id = WebAdmin.queryValue(req.query, "id")
        guard !id.isEmpty else { return json(["error": "缺少剧集编号"], status: 400) }
        if id == seriesID, !episodes.isEmpty {
            return json([
                "id": seriesID,
                "title": seriesTitle,
                "episodes": episodes.map { ["index": $0.number, "number": $0.number] },
            ])
        }
        let res = core.call("detail", ["id": id])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any],
              let detail = data["detail"] as? [String: Any] else {
            return json(["error": res["error"] as? String ?? "获取剧集失败"], status: 502)
        }
        let eps: [[String: Any]] = (detail["episodes"] as? [[String: Any]] ?? []).compactMap { e in
            guard let n = e["index"] as? Int else { return nil }
            return ["index": n, "number": n]
        }
        return json(["id": id, "title": detail["title"] as? String ?? "", "episodes": eps])
    }

    // MARK: - helpers

    private var tokenFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast/guoduo-token")
    }

    private static func loadToken() -> String {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast/guoduo-token")
        if let s = try? String(contentsOf: url, encoding: .utf8) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        let t = UUID().uuidString.lowercased()
        try? t.write(to: url, atomically: true, encoding: .utf8)
        return t
    }

    private func authed(_ req: HTTPRequest) -> Bool {
        guard let h = req.headers["authorization"] else { return false }
        let v = h.trimmingCharacters(in: .whitespaces)
        guard v.lowercased().hasPrefix("bearer ") else { return false }
        return v.dropFirst(7).trimmingCharacters(in: .whitespaces) == token
    }

    private func jsonBody(_ req: HTTPRequest) -> [String: Any] {
        guard !req.body.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private func json(_ obj: [String: Any], status: Int = 200) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json;charset=utf-8"], body: data)
    }
}
