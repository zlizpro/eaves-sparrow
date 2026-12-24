import Foundation
import Darwin

/// Nirvana Control protocol ("NVA" / 哔哩必连): binary long-connection protocol used by
/// 云视听小电视 (Bilibili TV) to control a receiver. Port of Macast NVAProtocol (nirvana.py v0.33).
///
/// Wire format (big-endian):
///   PING      e4 00 <counter:u32>                                   (server → client, 1/s)
///   SEND_CMD  e0 <2|3> <counter:u32> 01 07 "Command" <len:u8> <cmd> [ <len:u32> <json> ]
///   RET_CMD   c0 <0|1> <counter:u32> [ <len:u32> <json> ]
final class NVAManager: @unchecked Sendable {
    private let lock = NSLock()
    private var clients: [NVAClient] = []
    private var running = false
    private var core: DLNACore?
    private let wake = DispatchSemaphore(value: 0)   // signals accept()/stop() to the manager loop

    // shared episode list (from card/view_v2)
    private var playList: [BiliAPI.PlayItem] = []
    private var playIndex = 0
    private var mediaPlaying = false

    // MARK: - lifecycle

    func start(core: DLNACore) {
        lock.lock()
        self.core = core
        running = true
        lock.unlock()
        let t = Thread { [weak self] in self?.managerLoop() }
        t.name = "NVA_MANAGER"
        t.start()
        Log.shared.info("NVA manager started")
    }

    func stop() {
        lock.lock()
        running = false
        let cs = clients
        clients = []
        core = nil
        lock.unlock()
        for c in cs { c.terminate(reason: "manager stop") }
        wake.signal()
        Log.shared.info("NVA manager stopped")
    }

    private func liveClients() -> [NVAClient] {
        lock.lock(); defer { lock.unlock() }
        return clients.filter { !$0.isTerminated }
    }

    // MARK: - connection accept (called from the HTTP handoff closure)

    /// Take over the socket of a `SETUP` / `RESTORE` / `STARTRESTORE` request.
    func accept(fd: Int32, headers: [String: String], restore: Bool) {
        var tv = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))

        let session = headers["session"] ?? ""
        let uuid = headers["uuid"] ?? ""

        lock.lock()
        guard let core = core else {
            lock.unlock()
            close(fd)
            return
        }
        if !uuid.isEmpty, let existing = clients.first(where: { $0.uuid == uuid }) {
            if existing.session == session {
                // same device, same session: phone lost the TCP link and reconnected
                Log.shared.info("NVA reconnect (same session) uuid=\(nvaShort(uuid)) session=\(nvaShort(session))")
                existing.replaceSocket(fd)
            } else {
                // phone app restarted → new session, start from scratch
                Log.shared.info("NVA reconnect (new session) uuid=\(nvaShort(uuid)) old=\(nvaShort(existing.session)) new=\(nvaShort(session))")
                existing.terminate(reason: "session replaced")
                clients.removeAll { $0 === existing }
                let c = NVAClient(manager: self, fd: fd, session: session, uuid: uuid, core: core)
                clients.append(c)
            }
        } else {
            clients.append(NVAClient(manager: self, fd: fd, session: session, uuid: uuid, core: core))
            Log.shared.info("NVA new connection uuid=\(nvaShort(uuid)) session=\(nvaShort(session))")
        }
        // keep only the newest client per (uuid, session)
        var seen = Set<String>()
        var kept: [NVAClient] = []
        for c in clients.reversed() where !seen.contains(c.key) {
            seen.insert(c.key)
            kept.append(c)
        }
        clients = kept.reversed()
        lock.unlock()

        wake.signal()
        if restore {
            for c in liveClients() { c.pushState() }
        }
    }

    // MARK: - manager loop (poll fds, read frames, pings)

    private func managerLoop() {
        var lastPing = Date()
        while true {
            lock.lock(); let alive = running; lock.unlock()
            if !alive { break }
            let snapshot = liveClients()
            if snapshot.isEmpty {
                // Block until a client connects (accept signals) or stop() signals — no 10Hz polling
                _ = wake.wait(timeout: .now() + 5)
                continue
            }
            var pfds = snapshot.map { pollfd(fd: $0.currentFD, events: Int16(POLLIN), revents: 0) }
            let n = poll(&pfds, nfds_t(pfds.count), 300)
            if n > 0 {
                for (i, p) in pfds.enumerated() where p.revents != 0 {
                    snapshot[i].readAvailable()
                }
            }
            let now = Date()
            if now.timeIntervalSince(lastPing) >= 1.0 {
                lastPing = now
                for c in snapshot { c.sendPing() }
            }
        }
        Log.shared.info("NVA manager loop ended")
    }

    // MARK: - broadcasts (called from DLNACore hooks on a background queue)

    func broadcast(_ cmd: String, _ params: [String: Any]? = nil) {
        let cs = liveClients()
        guard !cs.isEmpty else { return }
        Log.shared.info("NVA broadcast \(cmd) \(params.map { "\($0)" } ?? "")")
        for c in cs { c.sendCmd(cmd, params) }
    }

    func setPlayList(_ items: [BiliAPI.PlayItem], index: Int) {
        playList = items
        playIndex = index
        Log.shared.info("NVA play list: \(items.count) items, index \(index)")
    }

    /// DLNA transport state changed → NVA OnPlayState / PLAY_SUCCESS / auto-next episode.
    func onTransportChange(_ state: String) {
        switch state {
        case "PLAYING":
            broadcast("OnPlayState", ["playState": 4])
            if !mediaPlaying {
                broadcast("PLAY_SUCCESS")
                mediaPlaying = true
            }
            return
        case "PAUSED_PLAYBACK":
            broadcast("OnPlayState", ["playState": 5])
            return
        case "STOPPED":
            broadcast("OnPlayState", ["playState": 7])
        case "NO_MEDIA_PRESENT":
            broadcast("OnPlayState", ["playState": 6])
            let nextIndex = playIndex + 1
            playIndex = nextIndex
            if nextIndex < playList.count {
                let next = playList[nextIndex]
                Log.shared.info("NVA auto-next episode \(nextIndex + 1): \(next.title)")
                if let c = liveClients().first { c.playNextEpisode(next) }
            } else {
                Log.shared.info("NVA: no more episodes")
            }
        default:
            break
        }
        mediaPlaying = false
    }

    func onProgress(position: Double, duration: Double) {
        guard duration > 0 else { return }
        broadcast("OnProgress", ["duration": Int(duration), "position": Int(position)])
    }
}

func nvaShort(_ s: String) -> String { String(s.suffix(4)) }

// MARK: - per-connection handler

final class NVAClient: @unchecked Sendable {
    private weak var manager: NVAManager?
    private let core: DLNACore
    let session: String
    let uuid: String
    var key: String { uuid + "|" + session }

    private let lock = NSLock()
    private let sendLock = NSLock()
    private var fd: Int32
    private var counter: UInt32 = 0
    private var cache = Data()
    private var _terminated = false
    private let cmdQueue = DispatchQueue(label: "MacastNext.nva.client")

    // playback identity (touched on cmdQueue)
    private var aid = ""
    private var oid = ""
    private var cid = ""
    private var epid = 0
    private var seasonId = 0
    private var roomId = 0
    private var accessKey = ""
    private var currentQn = 0
    private var desireQn = 0
    private var desireSpeed: Double = 1
    private var qnDesc: [String: Any] = ["curQn": 0, "supportQnList": [[String: Any]](), "userDesireQn": 0]
    private var playurlType = 1
    private var contentType = 1
    private var title = ""
    private var titleP = ""
    private var isPortrait = false
    private var danmakuSwitchSave = true

    init(manager: NVAManager, fd: Int32, session: String, uuid: String, core: DLNACore) {
        self.manager = manager
        self.fd = fd
        self.session = session
        self.uuid = uuid
        self.core = core
    }

    // MARK: - socket lifecycle

    var isTerminated: Bool {
        lock.lock(); defer { lock.unlock() }
        return _terminated
    }

    var currentFD: Int32 {
        lock.lock(); defer { lock.unlock() }
        return fd
    }

    func replaceSocket(_ newFd: Int32) {
        lock.lock()
        let old = fd
        fd = newFd
        counter = 0
        _terminated = false
        cache.removeAll()
        lock.unlock()
        if old >= 0 { shutdown(old, SHUT_RDWR); close(old) }
    }

    func terminate(reason: String) {
        lock.lock()
        if _terminated { lock.unlock(); return }
        _terminated = true
        let f = fd
        fd = -1
        cache.removeAll()
        lock.unlock()
        if f >= 0 { shutdown(f, SHUT_RDWR); close(f) }
        Log.shared.info("NVA client terminated (\(reason)) uuid=\(nvaShort(uuid)) session=\(nvaShort(session))")
    }

    // MARK: - send frames

    private static func be32(_ v: UInt32) -> [UInt8] {
        [UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]
    }

    private func sendRaw(_ bytes: [UInt8]) {
        sendLock.lock(); defer { sendLock.unlock() }
        let f = currentFD
        guard f >= 0 else { return }
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var off = 0
            while off < bytes.count {
                let n = Darwin.send(f, base.advanced(by: off), bytes.count - off, 0)
                if n <= 0 { break }
                off += n
            }
        }
    }

    private func jsonBytes(_ obj: [String: Any]) -> [UInt8]? {
        guard JSONSerialization.isValidJSONObject(obj),
              let d = try? JSONSerialization.data(withJSONObject: obj, options: []) else { return nil }
        return Array(d)
    }

    func sendPing() {
        guard !isTerminated else { return }
        lock.lock(); counter &+= 1; let c = counter; lock.unlock()
        sendRaw([0xE4, 0] + NVAClient.be32(c))
    }

    func sendRes(_ counter: UInt32, _ params: [String: Any]? = nil) {
        var b: [UInt8] = [0xC0]
        if let params = params, let json = jsonBytes(params) {
            b.append(1)
            b += NVAClient.be32(counter)
            b += NVAClient.be32(UInt32(json.count))
            b += json
        } else {
            b.append(0)
            b += NVAClient.be32(counter)
        }
        sendRaw(b)
    }

    func sendCmd(_ cmd: String, _ params: [String: Any]? = nil) {
        guard !isTerminated else { return }
        lock.lock(); counter &+= 1; let c = counter; lock.unlock()
        let cmdBytes = Array(cmd.utf8)
        let data = params.flatMap { jsonBytes($0) }
        var b: [UInt8] = [0xE0, data != nil ? 3 : 2]
        b += NVAClient.be32(c)
        b.append(1); b.append(7)
        b += Array("Command".utf8)
        b.append(UInt8(cmdBytes.count))
        b += cmdBytes
        if let d = data {
            b += NVAClient.be32(UInt32(d.count))
            b += d
        }
        sendRaw(b)
    }

    // MARK: - receive + frame parse

    func readAvailable() {
        let f = currentFD
        guard f >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 2048)
        let n = recv(f, &buf, buf.count, 0)
        if n <= 0 {
            if n < 0 {
                let e = errno
                if e == EINTR || e == EAGAIN || e == EWOULDBLOCK { return }
            }
            terminate(reason: "peer closed")
            return
        }
        lock.lock(); cache.append(contentsOf: buf[0..<n]); lock.unlock()
        parseCache()
    }

    private func parseCache() {
        lock.lock()
        let bytes = [UInt8](cache)
        lock.unlock()
        if bytes.isEmpty { return }

        func be32(_ o: Int) -> Int {
            (Int(bytes[o]) << 24) | (Int(bytes[o + 1]) << 16) | (Int(bytes[o + 2]) << 8) | Int(bytes[o + 3])
        }
        var cmds: [(String, UInt32, [String: Any]?)] = []
        var idx = 0
        while idx < bytes.count {
            if bytes.count - idx < 6 { break }
            let t = bytes[idx]
            if t != 0xE0 && t != 0xC0 { idx += 1; continue }
            let allL = Int(bytes[idx + 1])
            let ctr = UInt32(be32(idx + 2))
            if t == 0xE0 {
                // SEND_CMD from client
                guard allL == 2 || allL == 3 else { idx += 1; continue }
                if bytes.count - idx - 6 < 10 { break }
                let n = Int(bytes[idx + 6])
                let cmdL = Int(bytes[idx + 7])
                let cmdStr = String(bytes: bytes[(idx + 8)..<(idx + 15)], encoding: .utf8) ?? ""
                let methodL = Int(bytes[idx + 15])
                guard n == 1, cmdL == 7, cmdStr == "Command" else { idx += 1; continue }
                if allL == 2 {
                    if bytes.count - idx - 16 < methodL { break }
                    let method = String(bytes: bytes[(idx + 16)..<(idx + 16 + methodL)], encoding: .utf8) ?? ""
                    idx += 16 + methodL
                    cmds.append((method, ctr, nil))
                } else {
                    if bytes.count - idx - 16 < methodL + 4 { break }
                    let method = String(bytes: bytes[(idx + 16)..<(idx + 16 + methodL)], encoding: .utf8) ?? ""
                    let pStart = idx + 16 + methodL
                    let paramL = be32(pStart)
                    if bytes.count - pStart - 4 < paramL { break }
                    let pdata = Data(bytes[(pStart + 4)..<(pStart + 4 + paramL)])
                    idx = pStart + 4 + paramL
                    let params = (try? JSONSerialization.jsonObject(with: pdata)) as? [String: Any]
                    if params != nil { cmds.append((method, ctr, params)) }
                }
            } else {
                // RET_CMD from client — we reply with RET_CMD too by convention; just log
                if allL == 0 {
                    idx += 6
                } else {
                    if bytes.count - idx - 6 < 4 { break }
                    let paramL = be32(idx + 6)
                    if bytes.count - idx - 10 < paramL { break }
                    idx += 10 + paramL
                }
            }
        }
        if idx > 0 {
            lock.lock()
            if idx >= cache.count { cache.removeAll() } else { cache = cache.subdata(in: idx..<cache.count) }
            lock.unlock()
        }
        for (method, ctr, params) in cmds {
            cmdQueue.async { [weak self] in self?.handleCommand(method, counter: ctr, params: params) }
        }
    }

    // MARK: - core bridge

    private func fire(_ block: @escaping @Sendable () async -> Void) {
        Task { await block() }
    }

    private func coreStatus() -> DLNACore.NVAStatus {
        final class Box: @unchecked Sendable { var v: DLNACore.NVAStatus? }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        Task { [core] in
            box.v = await core.nvaStatus()
            sem.signal()
        }
        sem.wait()
        return box.v ?? DLNACore.NVAStatus(position: 0, duration: 0, volume: 0, mute: false,
                                             transport: .noMediaPresent, speed: 1, subVisible: true)
    }

    // MARK: - params helpers

    private func pStr(_ p: [String: Any], _ k: String, _ def: String = "") -> String {
        if let s = p[k] as? String { return s }
        if let n = p[k] as? NSNumber { return n.stringValue }
        return def
    }
    private func pInt(_ p: [String: Any], _ k: String, _ def: Int = 0) -> Int {
        if let n = p[k] as? NSNumber { return n.intValue }
        if let s = p[k] as? String, let i = Int(s) { return i }
        if let s = p[k] as? String, let d = Double(s) { return Int(d) }
        return def
    }
    private func pDbl(_ p: [String: Any], _ k: String, _ def: Double = 0) -> Double {
        if let n = p[k] as? NSNumber { return n.doubleValue }
        if let s = p[k] as? String, let d = Double(s) { return d }
        return def
    }
    private func pBool(_ p: [String: Any], _ k: String, _ def: Bool) -> Bool {
        if let b = p[k] as? Bool { return b }
        if let n = p[k] as? NSNumber { return n.boolValue }
        if let s = p[k] as? String {
            if s == "false" || s == "0" { return false }
            if s == "true" || s == "1" { return true }
        }
        return def
    }
    private func seekString(_ p: [String: Any]) -> String {
        if let n = p["seekTs"] as? NSNumber { return n.stringValue }
        if let s = p["seekTs"] as? String, !s.isEmpty { return s }
        return "0"
    }

    // MARK: - commands from client

    private func handleCommand(_ method: String, counter: UInt32, params: [String: Any]?) {
        let p = params ?? [:]
        Log.shared.info("NVA cmd \(method) counter=\(counter) params=\(p.keys.sorted())")
        switch method {
        case "GetVolume":
            sendRes(counter, ["volume": coreStatus().volume])

        case "SetVolume":
            let v = pInt(p, "volume", -1)
            if v >= 0 && v <= 100 {
                fire { [core] in _ = await core.handle(service: "RenderingControl", action: "SetVolume", params: ["DesiredVolume": String(v)]) }
            }

        case "Pause":
            sendRes(counter)
            fire { [core] in _ = await core.handle(service: "AVTransport", action: "Pause", params: [:]) }

        case "Resume":
            sendRes(counter)
            fire { [core] in _ = await core.handle(service: "AVTransport", action: "Play", params: [:]) }

        case "SendDanmaku":
            sendRes(counter)
            let content = pStr(p, "content")
            fire { [core] in await core.nvaShowText(L.t("暂未支持弹幕：", "Danmaku sending not supported: ") + content, durationMs: 4000) }

        case "SwitchDanmaku":
            sendRes(counter)
            let open = pBool(p, "open", true)
            fire { [core] in await core.nvaSetSubtitleVisible(open) }

        case "SwitchSpeed":
            let speed = pDbl(p, "speed", desireSpeed)
            if speed > 0 {
                desireSpeed = speed
                fire { [core] in
                    await core.nvaSetSpeed(speed)
                    await core.nvaShowText(L.t("修改倍速：", "Speed: ") + "\(speed)X", durationMs: 2000)
                }
            }

        case "SwitchQn":
            sendRes(counter)
            let qn = pInt(p, "qn", desireQn)
            desireQn = qn
            let (url, _) = getVideoURL()
            if let url = url {
                let pos = Int(coreStatus().position)
                sendPlayCmd(url: url, start: String(pos))
            }

        case "Stop":
            sendRes(counter)
            fire { [core] in _ = await core.handle(service: "AVTransport", action: "Stop", params: [:]) }

        case "Play":
            sendRes(counter)
            aid = pStr(p, "aid")
            oid = pStr(p, "oid", aid)
            cid = pStr(p, "cid")
            roomId = pInt(p, "roomId", 0)
            epid = pInt(p, "epId", 0)
            accessKey = pStr(p, "accessKey")
            currentQn = pInt(p, "userDesireQn", 0)
            desireQn = currentQn
            contentType = pInt(p, "contentType", 1)
            seasonId = pInt(p, "seasonId", 0)
            playurlType = 1
            danmakuSwitchSave = pBool(p, "danmakuSwitchSave", true)
            desireSpeed = pDbl(p, "userDesireSpeed", 1.0)
            title = ""
            if epid != 0 { oid = String(epid); playurlType = 2 }
            if roomId != 0 { playurlType = 4; oid = String(roomId) }
            let seekTs = seekString(p)
            let (url, qn) = getVideoURL()
            Log.shared.info("NVA Play aid=\(aid) cid=\(cid) type=\(playurlType) qn=\(currentQn) url=\(url?.prefix(80) ?? "nil") qnDesc=\(qn.keys.sorted())")
            if let url = url { sendPlayCmd(url: url, start: seekTs) }

        case "PlayUrl":
            sendRes(counter)
            title = pStr(p, "title")
            let url = pStr(p, "url")
            let start = applyPlayUrl(url)
            Log.shared.info("NVA PlayUrl title=\(title) cid=\(cid) start=\(start)")
            sendPlayCmd(url: url, start: start)

        case "Seek":
            sendRes(counter)
            let position = pDbl(p, "seekTs", 0)
            let dur = Int(coreStatus().duration)
            manager?.broadcast("OnProgress", ["duration": dur, "position": Int(position)])
            fire { [core] in await core.nvaSeek(seconds: position) }

        default:
            sendRes(counter)
        }
    }

    // MARK: - play state

    func pushState() {
        cmdQueue.async { [weak self] in self?.updatePlayState() }
    }

    private func updatePlayState() {
        let open = danmakuSwitchSave ? coreStatus().subVisible : true
        fire { [core] in await core.nvaSetSubtitleVisible(open) }
        let fullTitle = [title, titleP].filter { !$0.isEmpty }.joined(separator: " ")
        manager?.broadcast("OnDanmakuSwitch", ["open": open])
        manager?.broadcast("OnEpisodeSwitch", [
            "playItem": ["aid": aid, "cid": cid, "contentType": contentType, "epId": epid, "seasonId": seasonId],
            "qnDesc": qnDesc,
            "title": fullTitle,
        ])
        manager?.broadcast("OnQnSwitch", qnDesc)
        let cur = (coreStatus().speed * 100).rounded() / 100
        manager?.broadcast("SpeedChanged", ["currSpeed": cur, "supportSpeedList": [0.5, 0.75, 1, 1.25, 1.5, 2]])
    }

    private func fullTitle() -> String {
        [title, titleP].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func sendPlayCmd(url: String, start: String) {
        let t = fullTitle()
        let subOpen = danmakuSwitchSave ? coreStatus().subVisible : true
        let speed = desireSpeed
        let startSec = Double(start) ?? 0
        let cidCopy = cid
        let type = playurlType
        let contentTypeCopy = contentType
        let room = roomId

        fire { [core] in
            await core.nvaPlay(url: url, title: t, startSeconds: startSec, speed: speed, subtitleVisible: subOpen)
        }
        manager?.broadcast("OnPlayState", ["playState": 3])
        updatePlayState()

        DispatchQueue.global().async { [weak self] in
            guard let self = self else { return }
            if type == 4 {
                let t = L.t("直播间: ", "Live room: ") + "\(room)"
                self.fire { [core] in await core.nvaSetTitle(t) }
                return
            }
            if NVADanmaku.download(cid: cidCopy, to: NVADanmaku.subFilePath) {
                let path = NVADanmaku.subFilePath
                self.fire { [core] in await core.nvaSetSubtitleFile(path) }
            }
            if contentTypeCopy != 2 {
                self.getVideoInfo()
            }
        }
    }

    /// Auto-next episode: called from NVAManager.onTransportChange on a background queue.
    func playNextEpisode(_ item: BiliAPI.PlayItem) {
        cmdQueue.async { [weak self] in
            guard let self = self, !self.isTerminated else { return }
            self.cid = item.cid
            self.oid = item.aid
            self.aid = item.aid
            if item.epid != 0 {
                self.oid = String(item.epid)
                self.epid = item.epid
            }
            self.titleP = item.title
            let (url, _) = self.getVideoURL()
            if let url = url { self.sendPlayCmd(url: url, start: "0") }
        }
    }

    // MARK: - Bilibili API

    private func getVideoInfo() {
        let ep = epid, season = seasonId, o = oid, myCid = cid
        let (info, error) = BiliAPI.getVideoInfo(epid: ep, seasonId: season, oid: o)
        if let error = error {
            Log.shared.error("NVA get_video_info: \(error)")
            return
        }
        guard let info = info else { return }
        cmdQueue.async { [weak self] in
            guard let self = self else { return }
            self.title = info.title
            var playIndex = 0
            if let i = info.items.firstIndex(where: { Int($0.cid) == Int(myCid) }) {
                playIndex = i
                let it = info.items[i]
                self.isPortrait = it.isPortrait
                let t = [info.title, it.title].filter { !$0.isEmpty }.joined(separator: " ")
                self.fire { [core = self.core] in await core.nvaSetTitle(t) }
                Log.shared.info("NVA current episode \(i + 1) \(it.title)")
            }
            self.manager?.setPlayList(info.items, index: playIndex)
            // refresh OnEpisodeSwitch now that the real title is known
            self.updatePlayState()
        }
    }

    private func getVideoURL() -> (url: String?, qn: [String: Any]) {
        let params: [(String, String)] = [
            ("access_key", accessKey), ("actionKey", "appkey"), ("appkey", BiliAPI.appKey),
            ("build", "36700100"), ("cid", cid), ("fourk", "1"), ("is_proj", "1"),
            ("mobile_access_key", accessKey), ("object_id", oid), ("ogv_aid", aid),
            ("platform", "ios"), ("playurl_type", String(playurlType)), ("protocol", "0"),
            ("qn", String(desireQn)),
        ]
        guard let data = BiliAPI.GETSigned("https://api.bilibili.com/x/tv/playurl", params: params),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            Log.shared.error("NVA get_video_url: network error cid=\(cid)")
            return (nil, qnDesc)
        }
        let code = (obj["code"] as? NSNumber)?.intValue ?? -1
        guard code == 0, let d = obj["data"] as? [String: Any] else {
            Log.shared.error("NVA get_video_url: code=\(code) message=\(obj["message"] ?? "")")
            return (nil, qnDesc)
        }
        var qnSupport: [Int: [String: Any]] = [:]
        var order: [Int] = []
        func addQ(_ q: Int) -> [String: Any] {
            if qnSupport[q] == nil { qnSupport[q] = [:]; order.append(q) }
            return qnSupport[q] ?? [:]
        }
        for e in d["qn_extras"] as? [[String: Any]] ?? [] {
            let q = (e["qn"] as? NSNumber)?.intValue ?? 0
            var s = addQ(q)
            s["quality"] = q
            s["needVip"] = e["need_vip"] as? Bool ?? false
            s["needLogin"] = e["need_login"] as? Bool ?? false
            qnSupport[q] = s
        }
        for f in d["support_formats"] as? [[String: Any]] ?? [] {
            let q = (f["quality"] as? NSNumber)?.intValue ?? 0
            var s = addQ(q)
            s["description"] = f["new_description"] as? String ?? ""
            s["displayDesc"] = f["display_desc"] as? String ?? ""
            s["superscript"] = "Macast " + (f["superscript"] as? String ?? "")
            qnSupport[q] = s
        }
        currentQn = (d["quality"] as? NSNumber)?.intValue ?? 0
        let list = order.compactMap { qnSupport[$0] }
        qnDesc = ["curQn": currentQn, "supportQnList": list, "userDesireQn": desireQn]

        if let durl = d["durl"] as? [[String: Any]], let u = durl.first?["url"] as? String, !u.isEmpty {
            return (u, qnDesc)
        }
        if let dash = d["dash"] as? [String: Any], let vids = dash["video"] as? [[String: Any]],
           let u = vids.first?["base_url"] as? String, !u.isEmpty {
            return (u, qnDesc)
        }
        if let live = d["live_mobile"] as? [String: Any], let s = live["stream"] as? String, !s.isEmpty {
            return (s, qnDesc)
        }
        if let live = d["live_stream"] as? [String: Any], let flv = live["flv"] as? [String], let u = flv.first, !u.isEmpty {
            return (u, qnDesc)
        }
        Log.shared.error("NVA get_video_url: no playable url in response")
        return (nil, qnDesc)
    }

    /// `PlayUrl` carries `?nva_ext={"ver":2,"content":{...}}` with the episode metadata.
    private func applyPlayUrl(_ urlString: String) -> String {
        let key = "nva_ext="
        guard let r = urlString.range(of: key) else {
            Log.shared.error("NVA PlayUrl: no nva_ext in url")
            return "0"
        }
        let tail = urlString[r.upperBound...]
        let enc = String(tail.prefix { $0 != "&" && $0 != "#" })
        let decoded = enc.removingPercentEncoding ?? enc
        guard let data = decoded.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            Log.shared.error("NVA PlayUrl: cannot parse nva_ext")
            return "0"
        }
        let ver = (obj["ver"] as? NSNumber)?.intValue ?? -1
        if ver != 2 { Log.shared.error("NVA PlayUrl: unexpected nva_ext ver=\(ver)") }
        let content = obj["content"] as? [String: Any] ?? [:]
        qnDesc = ["curQn": 0,
                  "supportQnList": [["description": "", "displayDesc": "", "needLogin": false,
                                     "needVip": false, "quality": 0, "superscript": ""]],
                  "userDesireQn": 0]
        aid = pStr(content, "aid")
        oid = pStr(content, "oid", aid)
        cid = pStr(content, "cid")
        epid = pInt(content, "epId", 0)
        accessKey = pStr(content, "accessKey")
        currentQn = pInt(content, "userDesireQn", 0)
        desireQn = currentQn
        contentType = pInt(content, "contentType", 1)
        playurlType = 1
        seasonId = pInt(content, "seasonId", 0)
        desireSpeed = pDbl(content, "userDesireSpeed", 1.0)
        danmakuSwitchSave = pBool(content, "danmakuSwitchSave", true)
        if epid != 0 { oid = String(epid); playurlType = 2 }
        return seekString(content)
    }
}
