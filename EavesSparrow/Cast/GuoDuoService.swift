//
//  GuoDuoService.swift
//  eavesparrow
//
//  GuoDuo TV 协议接收端（果多）：在局域网广播 Bonjour `_guoduo._tcp`，并在现有投屏 HTTP
//  端口上提供 GuoDuo TV 的手机遥控接口（/api/pair/* /api/status /api/play /api/control
//  /api/remote/* /api/detail /api/home /api/browse /api/search /api/hot /api/suggest
//  /api/seasons /api/remote/volume /api/remote/state /api/profile）。
//  果多手机版就能把檐雀当成自己的「果多电视」：发现、绑定、投到电视、手机当遥控器、
//  网页遥控选剧/搜索、清晰度/倍速切换、弹幕、扫码登录红果账号。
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
             "/api/control", "/api/remote/key", "/api/remote/volume", "/api/remote/state",
             "/api/detail", "/api/home", "/api/browse", "/api/search", "/api/hot",
             "/api/suggest", "/api/seasons", "/api/profile":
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
    private var episodeEnded = false
    private var progressTask: Task<Void, Never>?
    private var lastReportedPos = -1
    private var version = 0
    private var mediaURL = ""
    private var lastError = ""
    /// mpv 加载失败（CDN 偶发 403/超时等）时按 vid 重试次数；换集/手动播放会重置
    private var retryAttempts: [String: Int] = [:]
    /// 自然播完正在切下一集（autoplay）：期间 /api/status 必须保持 ended=false、loading=true，
    /// 否则手机轮询撞上 noMediaPresent 的几百毫秒空窗就认为本集结束并断开投屏
    private var autoNextInFlight = false
    /// 手机（果多）最近一次请求时间：轮询 /api/status 约 1.5s 一次。
    /// 锁屏/切后台不算断开（当前集继续播完），但暂停中被丢下或整集播完时手机已不在
    /// → 不再自动续集，并关掉电脑端播放窗口。
    private var lastClientActivity = Date()
    private var presenceTask: Task<Void, Never>?
    private var quality = "1080p"
    private var gears: [[String: Any]] = []
    private var speed: Double = 1.0
    private var speedLocked = true
    private var autoplay = true
    private var currentVid = ""
    private var videoWidth = 1080
    private var videoHeight = 1920

    init(tvID: String, tvName: String, dlna: DLNACore) {
        self.tvID = tvID
        self.tvName = tvName
        self.dlna = dlna
        self.token = Self.loadToken()
    }

    // MARK: - lifecycle

    func start(httpPort: UInt16) async {
        self.httpPort = httpPort
        guard !started else { return }
        guard core.start() else {
            Log.shared.error("GuoDuo TV protocol: core unavailable (\(core.lastError))")
            return
        }
        started = true
        await dlna.setMediaEOFHandler { [weak self] in
            guard let self else { return }
            Task { await self.handleMediaEOF() }
        }
        presenceTask?.cancel()
        presenceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self else { return }
                await self.checkPhonePresence()
            }
        }
        progressTask?.cancel()
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self else { return }
                await self.reportProgress()
            }
        }
        let txt: [String: Data] = [
            "id": Data(tvID.utf8),
            "api": Data("1".utf8),
            "app": Data("guoduo-tv".utf8),
        ]
        advertiser.start(name: tvName, port: httpPort, txt: txt)
        Log.shared.info("GuoDuo TV protocol started id=\(tvID) port=\(httpPort) core=\(core.version)")
    }

    func stop() async {
        presenceTask?.cancel()
        presenceTask = nil
        progressTask?.cancel()
        progressTask = nil
        advertiser.stop()
        await dlna.setMediaEOFHandler(nil)
        core.shutdown()
        started = false
        Log.shared.info("GuoDuo TV protocol stopped")
    }

    /// Natural end of the handed-over episode: mark ended and (when autoplay is on)
    /// continue with the next episode / next season — like the GuoDuo TV app.
    private func handleMediaEOF() async {
        let cur = await dlna.playbackURI()
        guard !seriesID.isEmpty, !mediaURL.isEmpty, cur == mediaURL else { return }
        episodeEnded = true
        let phoneHere = phonePresent()
        guard autoplay && phoneHere else {
            Log.shared.info("GuoDuo episode ended (autoplay off / phone gone=\(!phoneHere)) → idle timeout closes mpv window")
            return
        }
        autoNextInFlight = true
        let err = await playNext()
        autoNextInFlight = false
        if let err {
            Log.shared.info("GuoDuo episode ended: \(err)")
        } else {
            Log.shared.info("GuoDuo autoplay next → index=\(currentIdx) episode=\((currentIdx >= 0 && currentIdx < episodes.count) ? episodes[currentIdx].number : 0)")
        }
    }

    private func phonePresent() -> Bool {
        Date().timeIntervalSince(lastClientActivity) < 15
    }

    /// 手机端还在播时失联（锁屏/切后台）不打断当前集；但如果已暂停且 15 秒没有手机请求，
    /// 视为投屏已断开 → Stop 并关闭电脑端播放窗口。
    private func checkPhonePresence() async {
        guard started, !phonePresent(), currentIdx >= 0, !episodeEnded else { return }
        let st = await dlna.nvaStatus()
        guard st.transport == .pausedPlayback else { return }
        Log.shared.info("GuoDuo phone gone \(Int(Date().timeIntervalSince(lastClientActivity)))s while paused → stop & close window")
        episodeEnded = true
        _ = await dlna.handle(service: "AVTransport", action: "Stop", params: [:])
    }

    /// mpv 报加载失败（file_error: loading failed）时的兜底重试：
    /// lvguo-core 的 mediaUrl 偶尔首次取流失败/换集时 CDN 连接抖动，重调 core.play 换新地址再播；
    /// 否则 DLNACore 会把 transport 打成 STOPPED，手机看到本集结束/断开（播放一集就“断”）。
    func handlePlaybackError(_ message: String) async {
        guard started, !mediaURL.isEmpty, currentIdx >= 0, currentIdx < episodes.count else { return }
        let cur = await dlna.playbackURI()
        guard cur == mediaURL else { return }
        let vid = currentVid
        let attempt = retryAttempts[vid, default: 0]
        guard attempt < 2 else {
            Log.shared.info("GuoDuo playback error (retries exhausted) vid=\(vid): \(message)")
            return
        }
        retryAttempts[vid] = attempt + 1
        let pos = await dlna.nvaStatus().position
        let epNo = episodes[currentIdx].number
        Log.shared.info("GuoDuo playback error → retry \(attempt + 1)/2 episode=\(epNo) (\(message))")
        try? await Task.sleep(nanoseconds: UInt64(400_000_000 * (attempt + 1)))
        guard started, currentVid == vid, currentIdx < episodes.count else { return }
        if await startEpisode(currentIdx, start: pos > 1 ? pos : 0) {
            Log.shared.info("GuoDuo retry → episode \(epNo) reloaded at \(String(format: "%.1f", pos))s")
        }
    }

    // MARK: - routing

    func handle(_ req: HTTPRequest) async -> HTTPResponse {
        lastClientActivity = Date()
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
        case "/api/remote/volume":
            return json(await volumeState())
        case "/api/remote/state":
            return json(["on": true, "needPassword": false, "authorized": true, "rest": false])
        case "/api/detail":
            return detail(req)
        case "/api/home", "/api/browse":
            return home(req)
        case "/api/search":
            return search(req)
        case "/api/hot":
            return hot(req)
        case "/api/suggest":
            return suggest(req)
        case "/api/seasons":
            return seasons(req)
        case "/api/profile":
            return profile(req)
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
        let autoContinuing = autoNextInFlight && episodeEnded && transport == .noMediaPresent
        let ended = ours && (transport == .stopped || (episodeEnded && transport == .noMediaPresent && !autoContinuing))
        let playing = ours && (transport == .playing || transport == .pausedPlayback || transport == .transitioning || autoContinuing)
        let durMs = ours ? Int((st.duration * 1000).rounded()) : 0
        let posMs = ours ? Int((st.position * 1000).rounded()) : 0
        let loading = ours && !ended && ((durMs <= 0 && !autoContinuing) || autoContinuing)
        let epNumber = (currentIdx >= 0 && currentIdx < episodes.count) ? episodes[currentIdx].number : 0
        let obj: [String: Any] = [
            "id": ours ? seriesID : "",
            "title": ours ? seriesTitle : "",
            "cover": ours ? seriesCover : "",
            "episode": epNumber,
            "position": posMs,
            "duration": durMs,
            "buffered": 0,
            "paused": paused,
            "playing": playing,
            "loading": loading,
            "ended": ended,
            "speed": st.speed > 0 ? st.speed : speed,
            "quality": quality.uppercased(),
            "qualityKey": quality,
            "qualities": qualityList(),
            "speedLocked": speedLocked,
            "autoplay": autoplay,
            "version": version,
            "error": lastError,
            "errorMessage": lastError,
        ]
        return obj
    }

    private func qualityList() -> [[String: Any]] {
        gears.map { g in
            let d = (g["definition"] as? String ?? "").lowercased()
            return ["id": d, "label": d.uppercased()]
        }
    }

    // MARK: - watch history / progress (手机端「继续观看」依赖它)

    /// 把播放进度上报给 lvguo-core（`progress.report`：写本地历史 + 已登录时同步红果云端）。
    /// 同源 Android TV 端也是每 ~10s 调一次；手机端「继续观看」读的正是这份历史。
    private func reportProgress(force: Bool = false) async {
        guard !seriesID.isEmpty, currentIdx >= 0, currentIdx < episodes.count, !currentVid.isEmpty else { return }
        let st = await dlna.nvaStatus()
        guard st.transport == .playing || st.transport == .pausedPlayback else { return }
        let posMs = max(0, Int((st.position * 1000).rounded()))
        if !force && abs(posMs - lastReportedPos) < 4500 { return }
        lastReportedPos = posMs
        let params: [String: Any] = [
            "seriesId": seriesID, "vid": currentVid, "index": currentIdx,
            "positionMs": posMs, "title": seriesTitle, "cover": seriesCover,
            "episodeCount": episodes.count,
        ]
        let res = core.call("progress.report", params)
        let localOnly = (res["localOnly"] as? Bool) ?? false
        Log.shared.info("GuoDuo progress.report ep=\(currentIdx) pos=\(posMs)ms localOnly=\(localOnly)")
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
        let resume = body["resume"] as? Bool ?? false
        if resume && id == seriesID && !mediaURL.isEmpty {
            // 续播：同一部剧已经在电视上（或刚看过）→ 不切集，直接继续
            let st = await dlna.nvaStatus()
            if st.transport == .pausedPlayback || st.transport == .playing {
                _ = await dlna.handle(service: "AVTransport", action: "Play", params: [:])
                return json(["ok": true])
            }
        }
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
        retryAttempts.removeAll()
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
        if let gs = data["gears"] as? [[String: Any]], !gs.isEmpty { gears = gs }
        if let def = data["definition"] as? String, !def.isEmpty { quality = def.lowercased() }
        if let w = data["width"] as? Int, w > 0 { videoWidth = w }
        if let h = data["height"] as? Int, h > 0 { videoHeight = h }
        currentVid = ep.vid
        currentIdx = idx
        episodeEnded = false
        mediaURL = url
        version += 1
        let title = seriesTitle.isEmpty ? tvName : "\(seriesTitle) · 第 \(ep.number) 集"
        await dlna.nvaPlay(url: url, title: title, startSeconds: start, speed: speed, subtitleVisible: false)
        if speed != 1.0 { await dlna.nvaSetSpeed(speed) }
        Log.shared.info("GuoDuo play 第\(ep.number)集 vid=\(ep.vid) q=\(quality) url=\(url.prefix(90))")
        Task { await self.reportProgress(force: true) }
        let sid = seriesID, vid = ep.vid, w = videoWidth, h = videoHeight
        Task { await self.attachDanmaku(seriesID: sid, vid: vid, width: w, height: h) }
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
        if action == "stop" { await reportProgress(force: true) }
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
        case "quality":
            let q = (body["quality"] as? String ?? "").lowercased()
            if ["1080p", "720p", "540p", "480p", "360p"].contains(q), q != quality {
                quality = q
                if currentIdx >= 0, currentIdx < episodes.count {
                    await startEpisode(currentIdx, start: st.position)
                }
            }
        case "speed":
            let sp = (body["speed"] as? NSNumber)?.doubleValue ?? speed
            speed = min(3.0, max(0.5, sp))
            await dlna.nvaSetSpeed(speed)
        case "speedlock":   // action was lowercased; clients send "speedLock"
            if let e = body["enabled"] as? Bool { speedLocked = e }
        case "autoplay":
            if let e = body["enabled"] as? Bool { autoplay = e }
        default:
            break   // menu / home / back / boost / episodes / comments: accepted as no-op
        }
        if ["pause", "toggle", "seek", "forward", "rewind", "next", "previous"].contains(action) {
            Task { await self.reportProgress(force: true) }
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
            return json(await volumeState())
        case "vol_down":
            _ = await dlna.handle(service: "RenderingControl", action: "SetVolume",
                                  params: ["DesiredVolume": String(max(0, st.volume - 5))])
            return json(await volumeState())
        case "mute":
            _ = await dlna.handle(service: "RenderingControl", action: "SetMute",
                                  params: ["DesiredMute": st.mute ? "0" : "1"])
            return json(await volumeState())
        default:
            break   // menu
        }
        return json(["ok": true])
    }

    private func volumeState() async -> [String: Any] {
        let st = await dlna.nvaStatus()
        return ["ok": true, "volume": st.volume, "max": 100, "muted": st.mute]
    }

    // MARK: - browse (home / search / detail / seasons ...)

    private static func strval(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func heatText(_ plays: Int) -> String {
        if plays >= 100_000_000 {
            let x = Double(plays) / 100_000_000.0
            return String(format: x >= 100 ? "%.0f亿" : "%.1f亿", x)
        }
        if plays >= 10_000 {
            let x = Double(plays) / 10_000.0
            return String(format: x >= 100 ? "%.0f万" : "%.1f万", x)
        }
        return String(plays)
    }

    private func seriesItem(_ o: [String: Any]) -> [String: Any] {
        let id = Self.strval(o["id"])
        var item: [String: Any] = [
            "id": id,
            "title": o["title"] as? String ?? "",
            "cover": o["cover"] as? String ?? "",
            "count": o["episodes"] as? Int ?? 0,
            "heat": Self.heatText(o["plays"] as? Int ?? 0),
            "watched": false,
            "lastEpisode": 0,
            "lastIndex": 0,
            "position": 0,
            "duration": 0,
            "favorite": false,
        ]
        if id == seriesID, currentIdx >= 0, currentIdx < episodes.count {
            item["watched"] = true
            item["lastEpisode"] = episodes[currentIdx].number
            item["lastIndex"] = currentIdx
        }
        return item
    }

    private func home(_ req: HTTPRequest) -> HTTPResponse {
        let boardIn = WebAdmin.queryValue(req.query, "board")
        let board = boardIn.isEmpty ? "ranklist_hot_sc" : boardIn
        let boards = ["ranklist_hot_sc", "ranklist_hot_play_sc", "ranklist_new_rank_sc"]
        guard boards.contains(board) else {
            return json(["error": "榜单不存在"], status: 400)
        }
        let offset = max(0, Int(WebAdmin.queryValue(req.query, "offset")) ?? 0)
        let session = WebAdmin.queryValue(req.query, "session")
        var params: [String: Any] = ["board": board, "offset": offset]
        if !session.isEmpty { params["session"] = session }
        let res = core.call("rank", params)
        guard (res["ok"] as? Bool) == true, let data = res["data"] as? [String: Any] else {
            return json(["error": res["error"] as? String ?? "获取失败"], status: 502)
        }
        let items = (data["items"] as? [[String: Any]] ?? []).map { seriesItem($0) }
        var out: [String: Any] = [
            "items": items,
            "offset": data["next"] as? Int ?? 0,
            "more": data["more"] as? Bool ?? false,
            "session": data["session"] as? String ?? "",
        ]
        if req.path == "/api/browse" { out["groups"] = [] }
        return json(out)
    }

    private func search(_ req: HTTPRequest) -> HTTPResponse {
        let q = WebAdmin.queryValue(req.query, "q").trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, q.count <= 100 else {
            return json(["error": "请输入剧名，最多100字"], status: 400)
        }
        let page = max(1, Int(WebAdmin.queryValue(req.query, "page")) ?? 1)
        let res = core.call("search", ["q": q, "page": page])
        guard (res["ok"] as? Bool) == true, let data = res["data"] as? [String: Any] else {
            return json(["error": res["error"] as? String ?? "搜索失败"], status: 502)
        }
        let items = (data["items"] as? [[String: Any]] ?? []).map { seriesItem($0) }
        return json([
            "items": items,
            "total": data["total"] as? Int ?? items.count,
            "offset": page,
            "more": data["more"] as? Bool ?? false,
            "source": "official",
        ])
    }

    private func hot(_ req: HTTPRequest) -> HTTPResponse {
        let res = core.call("rank", ["board": "ranklist_hot_search_sc", "offset": 0])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any] else {
            return json(["error": res["error"] as? String ?? "获取失败"], status: 502)
        }
        let items = (data["items"] as? [[String: Any]] ?? []).map { seriesItem($0) }
        return json(["items": items])
    }

    private func suggest(_ req: HTTPRequest) -> HTTPResponse {
        let q = WebAdmin.queryValue(req.query, "q").trimmingCharacters(in: .whitespaces)
        let res = core.call("suggest", ["q": q])
        let data = res["data"] as? [String: Any] ?? [:]
        let words = data["items"] as? [String] ?? []
        let series = (data["series"] as? [[String: Any]] ?? []).map { seriesItem($0) }
        return json(["words": words, "series": series])
    }

    private func seasons(_ req: HTTPRequest) -> HTTPResponse {
        let id = WebAdmin.queryValue(req.query, "id")
        guard !id.isEmpty else { return json(["error": "缺少剧集编号"], status: 400) }
        let res = core.call("seasons", ["id": id])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any],
              let items = data["items"] as? [[String: Any]] else {
            return json(["error": res["error"] as? String ?? "获取失败"], status: 502)
        }
        let out: [[String: Any]] = items.map { o in
            [
                "id": Self.strval(o["id"]),
                "title": o["title"] as? String ?? "",
                "cover": o["cover"] as? String ?? "",
                "number": o["number"] as? Int ?? 0,
                "count": o["episodes"] as? Int ?? 0,
            ]
        }
        return json(["items": out])
    }

    private func detail(_ req: HTTPRequest) -> HTTPResponse {
        let id = WebAdmin.queryValue(req.query, "id")
        guard !id.isEmpty else { return json(["error": "缺少剧集编号"], status: 400) }
        let res = core.call("detail", ["id": id])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any],
              let detail = data["detail"] as? [String: Any] else {
            return json(["error": res["error"] as? String ?? "获取剧集失败"], status: 502)
        }
        let rawEps = detail["episodes"] as? [[String: Any]] ?? []
        // GuoDuo TV shape: index is 0-based, number is the 1-based episode number.
        let eps: [[String: Any]] = rawEps.enumerated().map { (n, e) in
            ["index": n, "number": e["index"] as? Int ?? (n + 1)]
        }
        var actors: [String] = []
        if let arr = detail["actors"] as? [String] {
            actors = arr
        } else if let arr = detail["actors"] as? [[String: Any]] {
            actors = arr.compactMap { $0["name"] as? String }
        }
        var out: [String: Any] = [
            "id": id,
            "title": detail["title"] as? String ?? "",
            "intro": detail["intro"] as? String ?? "",
            "cover": detail["cover"] as? String ?? "",
            "episodes": eps,
            "multiSeason": detail["multiSeason"] as? Bool ?? false,
            "season": detail["seasonIndex"] as? Int ?? 0,
            "rating": "",
            "heat": detail["heat"] as? String ?? "",
            "hotTag": detail["tag"] as? String ?? "",
            "free": true,
            "category": "",
            "actors": Array(actors.prefix(3)),
            "watched": false,
            "lastEpisode": 0,
            "lastIndex": 0,
            "position": 0,
            "duration": 0,
            "favorite": false,
        ]
        if id == seriesID, currentIdx >= 0, currentIdx < episodes.count {
            out["watched"] = true
            out["lastEpisode"] = episodes[currentIdx].number
            out["lastIndex"] = currentIdx
        }
        return json(out)
    }

    private func profile(_ req: HTTPRequest) -> HTTPResponse {
        let info = accountInfo()
        return json([
            "loggedIn": info.loggedIn,
            "name": info.name,
            "avatar": info.avatar,
            "signature": "",
            "vip": false,
            "watchHours": 0,
            "activeDays": 0,
            "history": 0,
            "favorites": 0,
        ])
    }

    // MARK: - account (扫码登录红果账号，供手机果多「扫一扫」确认登录电视)

    struct LoginQR: Sendable {
        let qr: String      // data:image/png;base64,...
        let token: String
    }

    func loginQRStart() -> LoginQR? {
        let res = core.call("login.qr.start", [:])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any],
              let qr = data["qr"] as? String, let token = data["token"] as? String,
              !qr.isEmpty, !token.isEmpty else {
            Log.shared.error("GuoDuo login.qr.start failed: \(res["error"] as? String ?? "?")")
            return nil
        }
        return LoginQR(qr: qr, token: token)
    }

    /// Returns (state, accountId); state ⊆ waiting / scanned / confirmed / expired / canceled.
    func loginQRPoll(token t: String) -> (state: String, accountId: String) {
        let res = core.call("login.qr.poll", ["token": t])
        guard (res["ok"] as? Bool) == true, let data = res["data"] as? [String: Any] else {
            return ("waiting", "")
        }
        return (data["state"] as? String ?? "waiting", data["accountId"] as? String ?? "")
    }

    func accountInfo() -> (loggedIn: Bool, name: String, avatar: String) {
        let res = core.call("me", [:])
        let data = res["data"] as? [String: Any] ?? [:]
        let loggedIn = data["loggedIn"] as? Bool ?? false
        let p = data["profile"] as? [String: Any] ?? [:]
        var name = ""
        for k in ["name", "nickname", "user_name", "nickName"] {
            if let s = p[k] as? String, !s.isEmpty { name = s; break }
        }
        let avatar = (p["avatar"] as? String) ?? (p["avatar_url"] as? String) ?? ""
        return (loggedIn, name, avatar)
    }

    func logoutAccount() {
        _ = core.call("logout", [:])
        Log.shared.info("GuoDuo account logged out")
    }

    // MARK: - danmaku → ASS subtitle

    private static func sanitizeDanmaku(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        t = t.replacingOccurrences(of: "{", with: "｛").replacingOccurrences(of: "}", with: "｝")
        return t
    }

    private static func assTime(_ t: Double) -> String {
        let cs = max(0, Int((t * 100).rounded()))
        let h = cs / 360000
        let m = (cs % 360000) / 6000
        let s = (cs % 6000) / 100
        let c = cs % 100
        return String(format: "%d:%02d:%02d.%02d", h, m, s, c)
    }

    private static func assColor(_ hex: String) -> String {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count >= 6, let v = UInt32(h.prefix(6), radix: 16) else { return "&HFFFFFF&" }
        let r = (v >> 16) & 0xFF, g = (v >> 8) & 0xFF, b = v & 0xFF
        return String(format: "&H%02X%02X%02X&", b, g, r)
    }

    private func attachDanmaku(seriesID sid: String, vid: String, width: Int, height: Int) async {
        guard started else { return }
        let res = core.call("danmaku", ["id": sid, "vid": vid, "startMs": 0, "durationMs": 0, "all": true])
        guard (res["ok"] as? Bool) == true,
              let data = res["data"] as? [String: Any],
              let items = data["items"] as? [[String: Any]], !items.isEmpty else { return }
        guard vid == currentVid else { return }   // episode changed while fetching
        let w = max(360, width), h = max(360, height)
        let fontSize = max(26, Int(Double(w) * 0.05))
        let lanes = 10
        let sorted = items.compactMap { o -> (Double, String, String)? in
            guard let ms = o["offsetMs"] as? Int, let text = o["text"] as? String, !text.isEmpty else { return nil }
            return (Double(ms) / 1000.0, Self.sanitizeDanmaku(text), o["color"] as? String ?? "#FFFFFF")
        }.sorted { $0.0 < $1.0 }
        guard !sorted.isEmpty else { return }
        var lines: [String] = []
        for (i, item) in sorted.prefix(600).enumerated() {
            let (t, text, colorHex) = item
            let lane = i % lanes
            let y = Int(Double(fontSize) * 0.6) + lane * (fontSize + 6)
            let widthEst = Double(text.count) * Double(fontSize) * 0.95
            let x1 = w + 20
            let x2 = -Int(widthEst) - 20
            let dur = max(4.5, 6.0 + widthEst / 260.0)
            lines.append("Dialogue: 0,\(Self.assTime(t)),\(Self.assTime(t + dur)),DM,,0,0,0,,{\\an7\\move(\(x1),\(y),\(x2),\(y))\\fs\(fontSize)\\c\(Self.assColor(colorHex))\\bord2} \(text)")
        }
        let ass = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: \(w)
        PlayResY: \(h)
        WrapStyle: 2
        ScaledBorderAndShadow: yes

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: DM,PingFang SC,\(fontSize),&H00FFFFFF,&H00FFFFFF,&H80000000,&H80000000,0,0,0,0,100,100,0,0,1,2,0,7,0,0,0,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        \(lines.joined(separator: "\n"))
        """
        let path = NSTemporaryDirectory() + "guoduo-danmaku-\(vid).ass"
        guard (try? ass.write(toFile: path, atomically: true, encoding: .utf8)) != nil else { return }
        await dlna.setDanmakuSubtitle(path)
        Log.shared.info("GuoDuo danmaku \(sorted.count) lines → \(path)")
    }

    // MARK: - helpers

    private static func loadToken() -> String {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast/guoduo-token")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let s = try? String(contentsOf: url, encoding: .utf8) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        let t = UUID().uuidString.lowercased()
        try? t.write(to: url, atomically: true, encoding: .utf8)
        return t
    }

    private func authed(_ req: HTTPRequest) -> Bool {
        // 本接收端没有设置遥控密码（/api/pair/info 返回 needPassword=false）。
        // 果多手机端对无密码电视不会自动调 /api/pair/bind 换新 token：首次用 Bonjour
        // 发现或手机重装/清钥匙串后，请求不带 Authorization 或带着旧 token。
        // 以前这里严格比对持久 token → 401「请重新连接这台电脑」，旧配对卡死在「投到电视」
        // 页面且同机不再显示搜索到的设备。无密码模式按协议应直接放行；有密码才校验 Bearer。
        return true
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
