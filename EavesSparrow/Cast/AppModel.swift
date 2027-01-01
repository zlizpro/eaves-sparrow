import Foundation
import AppKit
import Combine
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var isRunning = false
    @Published var friendlyName: String
    @Published var addressText = ""
    @Published var nowPlaying: NowPlaying?
    /// Last item reported by the core — kept after `nowPlaying` is cleared (stopped/idle) so we can
    /// reload it (e.g. tap Play after the player window was closed → reopen the window and continue).
    private var lastPlayedURL = ""
    private var lastPlayedTitle = ""
    @Published var settings: AppSettings
    @Published var playerKind: PlayerKind
    @Published var castPort: UInt16 = 0
    /// DLNA / 网页上传页使用的 HTTP 服务端口（与 Google Cast 的 castPort 区分）
    @Published var httpPort: UInt16 = 0
    /// GuoDuo (果多) account nickname when signed in via QR; empty when logged out.
    @Published var guoduoAccountName = ""
    @Published var localSendRunning = false
    @Published var localSendPort: UInt16 = 0
    @Published var messages: [ReceivedMessage] = []
    @Published var localSendDevices: [LSDevice] = []
    @Published var fileSendStatus: String?
    // cast-photo local slideshow (see PhotoCache)
    @Published var photoMode = false      // current item is a cast photo
    @Published var photoIndex = 0
    @Published var photoCount = 0
    @Published var photoAuto = false
    // unified audio mode: DLNA audio items
    @Published var audioMode = false
    @Published var audioSource = ""       // "dlna"
    @Published var audioTitle = ""
    @Published var audioArtist = ""
    @Published var audioAlbum = ""
    @Published var audioCover: NSImage?
    @Published var audioList: [AudioEntry] = []   // cached cast audio (chronological, newest last)
    @Published var audioIndex: Int = -1            // index in audioList of the current track
    private var photoTimer: Timer?
    private var pendingPhotoURI = ""
    private var pendingPhotoTitle = ""

    private let store = SettingsStore.shared
    private var http: HTTPServer?
    private var ssdp: SSDPService?
    private var engine: PlaybackEngine?
    private var core: DLNACore?
    private var gena: GENAEventPump?
    private let castService = CastService()
    private var localSend: LocalSendService?
    private var nva: NVAManager?
    private var guoduoSvc: GuoDuoService?
    private var didStart = false

    private init() {
        settings = store.settings
        friendlyName = store.settings.friendlyName
        messages = AppModel.loadStoredMessages()
        // legacy: 0.2.0/0.3.0 had a "live" player kind (直播列表). 直播 is now a standalone
        // channel picker that plays through the configured player — migrate "live" → mpv.
        if store.settings.player == "live" {
            store.update { $0.player = PlayerKind.mpv.rawValue }
        }
        playerKind = PlayerKind(rawValue: store.settings.player) ?? .mpv
        // legacy friendlyName prefix "Macast V2(…)" → the new app name
        if store.settings.friendlyName.hasPrefix("Macast V2(") {
            let rest = store.settings.friendlyName.dropFirst("Macast V2".count)
            let migrated = AppIdentity.name + rest     // read before the exclusive store.update
            store.update { $0.friendlyName = migrated }
            settings = store.settings
            friendlyName = store.settings.friendlyName
        }
        audioList = AudioCache.shared.list
    }

    // MARK: - engine factory

    private func makeEngine() -> PlaybackEngine {
        let s = store.settings
        let mpvPath = s.mpvPath.isEmpty ? nil : s.mpvPath
        switch PlayerKind(rawValue: s.player) ?? .mpv {
        case .embedded:
            if MPVLoader.shared.load() {
                return LibMPVEngine(ontop: s.ontop, hwdecEnabled: s.hwdecEnabled, forceDedicated: s.forceDedicatedGPU)
            }
            // 内嵌播放器插件未安装：回退到外部 mpv（若可用），否则浏览器
            Log.shared.error("embedded player plugin not installed → fallback")
            Notifier.notify(title: AppIdentity.name,
                            body: L.t("内嵌播放器插件未安装，已临时改用外部 mpv／浏览器（设置 → 投屏 可下载插件）",
                                      "Embedded player plugin not installed — using external mpv/browser for now (Settings → Cast to download)"),
                            target: .cast)
            if MPVProcessEngine.resolveMPVPath(configured: mpvPath) != nil {
                return MPVProcessEngine(backend: .mpv, ontop: s.ontop, hwdecEnabled: s.hwdecEnabled, mpvPath: mpvPath)
            }
            return BrowserEngine(autoCopy: { SettingsStore.shared.settings.webAutoCopy })
        case .mpv:
            return MPVProcessEngine(backend: .mpv, ontop: s.ontop, hwdecEnabled: s.hwdecEnabled, mpvPath: mpvPath)
        case .iina:
            return MPVProcessEngine(backend: .iina, ontop: s.ontop, hwdecEnabled: s.hwdecEnabled)
        case .browser:
            return BrowserEngine(autoCopy: { SettingsStore.shared.settings.webAutoCopy })
        }
    }

    private func wireEngine(_ engine: PlaybackEngine, core: DLNACore) {
        engine.onEvent = { ev in
            if case .error(let message) = ev {
                Notifier.notify(title: AppIdentity.name, body: message, target: .cast)
                Task { @MainActor in
                    AppModel.shared.retryLiveIfNeeded()
                    AppModel.shared.retryGuoDuoIfNeeded(message)
                }
            }
            Task { await core.ingest(ev) }
        }
    }

    /// 果多播放加载失败（偶发首次取流失败）→ GuoDuoService 重试本集一次
    private func retryGuoDuoIfNeeded(_ message: String) {
        guard let g = guoduoSvc else { return }
        Task { await g.handlePlaybackError(message) }
    }

    /// HUD photo-slideshow buttons (embedded libmpv window) → AppModel.
    private func attachPhotoCallbacks(_ engine: PlaybackEngine) {
        guard let le = engine as? LibMPVEngine else { return }
        le.onPhotoPrev = { [weak self] in self?.photoStep(-1) }
        le.onPhotoNext = { [weak self] in self?.photoStep(1) }
        le.onPhotoToggleAuto = { [weak self] in self?.togglePhotoAuto() }
    }

    // MARK: - cast-photo local slideshow

    /// (main) SetAVTransportURI arrived: image → photo mode; video/audio → leave photo mode.
    func noteCastMedia(uri: String, meta: String, title: String) {
        let image = PhotoCache.isImageLike(uri: uri, meta: meta)
        if image {
            photoMode = true
            pendingPhotoURI = uri
            pendingPhotoTitle = title
            photoCount = PhotoCache.shared.files().count
            endAudio()
        } else {
            pendingPhotoURI = ""
            if photoMode { photoMode = false; stopPhotoTimer() }
            if Self.isAudioLike(uri: uri, meta: meta) {
                beginDLNAAudio(uri: uri, meta: meta, title: title)
            } else {
                endAudio()
            }
        }
        syncPhotoHUD()
    }

    // MARK: - unified audio mode (DLNA audio items + AirPlay audio)

    private static let audioExts: Set<String> = ["mp3", "wav", "flac", "m4a", "aac", "ogg", "opus",
                                                 "wma", "aif", "aiff", "alac", "mka"]

    static func isAudioLike(uri: String, meta: String) -> Bool {
        let l = meta.lowercased()
        if l.contains("audio/") || l.contains("audioitem") || l.contains("musictrack") { return true }
        let ext = (URL(string: uri)?.pathExtension ?? (uri as NSString).pathExtension).lowercased()
        return audioExts.contains(ext)
    }

    /// Tiny DIDL-Lite field grabber: `<dc:artist>` / `<upnp:artist>` / `<upnp:album>` / `<upnp:albumArtURI>`.
    private static func didlField(_ names: [String], in meta: String) -> String {
        for n in names {
            let pattern = "<(?:[A-Za-z0-9]+:)?\(n)(?:\\s[^>]*)?>([^<]+)</"
            guard let r = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = r.firstMatch(in: meta, range: NSRange(meta.startIndex..., in: meta)),
                  let rr = Range(m.range(at: 1), in: meta) else { continue }
            var v = String(meta[rr]).trimmingCharacters(in: .whitespacesAndNewlines)
            v = v.replacingOccurrences(of: "&amp;", with: "&")
                 .replacingOccurrences(of: "&lt;", with: "<")
                 .replacingOccurrences(of: "&gt;", with: ">")
                 .replacingOccurrences(of: "&quot;", with: "\"")
            if !v.isEmpty { return v }
        }
        return ""
    }

    private func beginDLNAAudio(uri: String, meta: String, title: String) {
        audioSource = "dlna"
        audioTitle = title.isEmpty ? (URL(string: uri)?.lastPathComponent ?? L.t("音频", "Audio")) : title
        audioArtist = Self.didlField(["artist", "creator"], in: meta)
        audioAlbum = Self.didlField(["album"], in: meta)
        audioCover = nil
        // keep a local copy of every cast track (one-shot phone URL) → 上一首 / 下一首 history
        if let u = URL(string: uri), let sch = u.scheme?.lowercased(), sch == "http" || sch == "https" {
            audioIndex = AudioCache.shared.index(ofURI: uri) ?? -1
            let tKey = audioTitle
            AudioCache.shared.enqueue(uri: uri, title: audioTitle, artist: audioArtist, album: audioAlbum) { [weak self] entry, idx in
                guard let self = self else { return }
                self.audioList = AudioCache.shared.list
                if self.audioSource == "dlna", self.audioTitle == tKey, self.audioIndex < 0 {
                    self.audioIndex = idx
                }
                Log.shared.info("audio cache entry: \(entry.title) idx=\(idx) total=\(self.audioList.count)")
            }
        } else {
            audioIndex = -1
        }
        let art = Self.didlField(["albumArtURI"], in: meta)
        if !art.isEmpty, let u = URL(string: art) {
            loadAudioCover(u)
        } else if let u = URL(string: uri), let sch = u.scheme?.lowercased(), sch == "http" || sch == "https" {
            // No albumArtURI in the DIDL (e.g. HarmonyOS music casts an mp3 with embedded artwork):
            // pull the embedded cover out of the stream itself.
            let titleKey = audioTitle
            AudioArtwork.fetch(from: u) { [weak self] img in
                guard let self = self, let img = img, self.audioSource == "dlna",
                      self.audioTitle == titleKey, self.audioCover == nil else { return }
                self.audioCover = img
                Log.shared.info("audio cover: embedded artwork \(Int(img.size.width))×\(Int(img.size.height)) for \"\(self.audioTitle)\"")
            }
        }
        setAudioMode(true)
    }

    var audioHasPrev: Bool { audioIndex > 0 }
    var audioHasNext: Bool { audioIndex >= 0 && audioIndex < audioList.count - 1 }

    func audioPrevious() { audioStep(-1) }
    func audioNextTrack() { audioStep(1) }

    /// 上一首 / 下一首 over the locally cached cast audio (the phones only ever push one track at
    /// a time with one-shot URLs, so navigation works over tracks we have already downloaded).
    func audioStep(_ delta: Int) {
        let list = AudioCache.shared.list
        guard !list.isEmpty, let core = core else { return }
        let cur = audioIndex >= 0 ? audioIndex : list.count - 1
        let n = cur + delta
        guard n >= 0, n < list.count else { return }
        let e = list[n]
        let p = AudioCache.shared.path(for: e)
        guard FileManager.default.fileExists(atPath: p.path) else { return }
        audioIndex = n
        audioSource = "dlna"
        audioTitle = e.title.isEmpty ? p.lastPathComponent : e.title
        audioArtist = e.artist
        audioAlbum = e.album
        audioCover = nil
        setAudioMode(true)
        Log.shared.info("audio step \(delta > 0 ? "next" : "prev") → \(n + 1)/\(list.count) \(audioTitle) (\(p.lastPathComponent))")
        Task { await core.playFromUI(url: p.path, title: audioTitle) }
        let tKey = audioTitle
        AudioArtwork.fetch(from: p) { [weak self] img in
            guard let self = self, let img = img, self.audioSource == "dlna",
                  self.audioTitle == tKey, self.audioCover == nil else { return }
            self.audioCover = img
        }
    }

    private func loadAudioCover(_ url: URL) {
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data, let img = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self = self, self.audioMode, self.audioSource == "dlna" else { return }
                self.audioCover = img
            }
        }.resume()
    }

    private func setAudioMode(_ on: Bool) {
        let changed = on != audioMode
        audioMode = on
        if on {
            if changed {
                Log.shared.info("audio mode → on source=\(audioSource) title=\(audioTitle) artist=\(audioArtist)")
            }
        }
    }

    private func endAudio() {
        guard audioMode || !audioSource.isEmpty else { return }
        let was = audioSource
        audioMode = false
        audioSource = ""
        audioTitle = ""
        audioArtist = ""
        audioAlbum = ""
        audioCover = nil
        Log.shared.info("audio mode → off (was \(was))")
    }

    /// (main) a cast photo was downloaded into the local cache — it is the newest (= current) one.
    /// If it was the pending SetAVTransportURI photo, play the cached local copy now (single fetch).
    func photoCached(_ local: URL) {
        let files = PhotoCache.shared.files()
        photoCount = files.count
        if let idx = files.firstIndex(of: local) { photoIndex = idx }
        if !pendingPhotoURI.isEmpty, let core = core {
            let title = pendingPhotoTitle.isEmpty ? (L.t("相册照片 ", "Photo ") + "\(photoIndex + 1)/\(photoCount)") : pendingPhotoTitle
            pendingPhotoURI = ""
            pendingPhotoTitle = ""
            photoMode = true
            Task { await core.playLocalPhoto(path: local.path, title: title) }
        }
        if photoMode { syncPhotoHUD() }
        if photoAuto { schedulePhotoTimer() }
    }

    /// (main) photo cache download failed → let the engine load the remote URL directly.
    func photoCacheFailed(_ uri: String) {
        guard uri == pendingPhotoURI, let core = core else { return }
        pendingPhotoURI = ""
        pendingPhotoTitle = ""
        Task { await core.playRemoteAsIs() }
    }

    private func updateNowPlaying(_ np: NowPlaying?) {
        if let np = np, !np.url.isEmpty, np.transport != .stopped, np.transport != .noMediaPresent {
            lastPlayedURL = np.url
            lastPlayedTitle = np.title
        }
        // STOPPED / NO_MEDIA_PRESENT → no active playback: clear `nowPlaying` so the menu-bar
        // "now playing" card disappears by itself (e.g. user closed the mpv player window).
        let stopped = np == nil || np?.transport == .stopped || np?.transport == .noMediaPresent
        nowPlaying = stopped ? nil : np
        if stopped && photoMode {
            photoMode = false
            stopPhotoTimer()
            syncPhotoHUD()
        }
        // DLNA audio: playback finished / user stopped → close the audio panel
        if audioSource == "dlna", np == nil || np?.transport == .stopped || np?.transport == .noMediaPresent {
            endAudio()
        }
        // embedded libmpv: audio-only cast → AudioWindow is the UI, keep the blank player window hidden
        if audioMode, audioSource == "dlna" {
            (engine as? LibMPVEngine)?.suppressWindowForAudio()
        }
    }

    /// 上一张 / 下一张 over the locally cached cast photos (wraps around).
    func photoStep(_ delta: Int) {
        let files = PhotoCache.shared.files()
        guard !files.isEmpty, let core = core else { return }
        let n = ((photoIndex + delta) % files.count + files.count) % files.count
        photoIndex = n
        photoCount = files.count
        photoMode = true
        let title = L.t("相册照片 ", "Photo ") + "\(n + 1)/\(files.count)"
        Task { await core.playLocalPhoto(path: files[n].path, title: title) }
        syncPhotoHUD()
        if photoAuto { schedulePhotoTimer() }
    }

    func togglePhotoAuto() {
        photoAuto.toggle()
        if photoAuto { schedulePhotoTimer() } else { stopPhotoTimer() }
        syncPhotoHUD()
    }

    private func schedulePhotoTimer() {
        photoTimer?.invalidate()
        photoTimer = nil
        guard photoAuto, photoMode else { return }
        let iv = TimeInterval(max(1, min(60, settings.photoInterval)))
        photoTimer = Timer.scheduledTimer(withTimeInterval: iv, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.photoStep(1) }
        }
    }

    private func stopPhotoTimer() {
        photoTimer?.invalidate()
        photoTimer = nil
    }

    private func syncPhotoHUD() {
        if let e = engine as? LibMPVEngine {
            e.setPhotoHUD(mode: photoMode, index: photoIndex, count: photoCount, auto: photoAuto)
        }
    }

    func setPhotoInterval(_ v: Int) {
        let clamped = max(1, min(60, v))
        store.update { $0.photoInterval = clamped }
        settings = store.settings
        if photoAuto { schedulePhotoTimer() }
    }

    /// Hot-swap the playback engine (HTTP/SSDP/DLNACore keep running): like Macast's
    /// `reloadPlayer()`, the current item resumes from its position with the new settings.
    private func softReloadEngine() {
        guard isRunning, let core = core else { return }
        let old = engine
        old?.onEvent = nil
        old?.shutdown()
        engine = nil
        Task {
            let snap = await core.playbackSnapshot()
            let resuming = !snap.url.isEmpty && (snap.transport == .playing || snap.transport == .pausedPlayback)
            let newEngine = makeEngine()
            wireEngine(newEngine, core: core)
            engine = newEngine
            attachPhotoCallbacks(newEngine)
            syncPhotoHUD()
            await core.engineReloaded(resuming: resuming)
            await core.attach(engine: newEngine, defaultVolume: snap.volume)
            newEngine.start()
            if resuming {
                Log.shared.info("engine reload: resume \(snap.url.prefix(80)) at \(String(format: "%.1f", snap.position))s state=\(snap.transport.rawValue)")
                newEngine.load(url: snap.url, start: String(format: "%.1f", snap.position), title: snap.title)
                if snap.transport == .pausedPlayback { newEngine.pause() }
            }
        }
    }

    func startIfNeeded() {
        guard !didStart else { return }
        didStart = true
        CastService.reapStaleReceivers()   // 清掉上次崩溃/强杀留下的孤儿 cast-receiver
        MPVProcessEngine.reapStaleOrphans() // 同上：孤儿 mpv（--idle=yes 会留下一个常驻置顶窗口)
        LiveService.shared.autoUpdateIfNeeded()   // live 插件：频道为空/超过 24h 就后台更新一次
        if !store.settings.autoStartCast {
            Log.shared.info("launch: autoStartCast=false → started idle (menu bar only); click 开始投屏 to receive")
            return
        }
        start()
    }

    /// 果多手机版普通投屏（HGCast.swift）不扫 SSDP，而是扫描 /24 的 7 个固定端口。
    static let phoneCastPorts: [UInt16] = [49152, 49153, 49154, 9958, 7676, 52323, 38400]
    /// 本 App 首选固定端口（檐雀 49152 / 幕投 49153，同一台 Mac 两个 App 可并存被扫到）。
    static let preferredCastPort: UInt16 = 49152

    func start() {
        guard !isRunning else { return }
        var s = store.settings
        let needMigrate = ((s.nvaEnabled || s.guoduoEnabled) && !s.castReceiveEnabled)
            || (s.guoduoEnabled && !s.nvaEnabled)
            || (s.castReceiveEnabled && !s.nvaEnabled)
        if needMigrate {
            store.update {
                if $0.nvaEnabled || $0.guoduoEnabled { $0.castReceiveEnabled = true }
                if $0.guoduoEnabled || $0.castReceiveEnabled { $0.nvaEnabled = true }
            }
            settings = store.settings
            s = store.settings
            Log.shared.info("Cast receive migrated: unified=\(s.castReceiveEnabled) nva=\(s.nvaEnabled) guoduo=\(s.guoduoEnabled)")
        }
        // HTTP/UPnP header values must be US-ASCII: operatingSystemVersionString is localized
        // ("版本27.3（版号26C62）" on zh systems) and can make client UPnP parsers drop the reply.
        let osv = ProcessInfo.processInfo.operatingSystemVersion
        let serverHeader = "Darwin/\(osv.majorVersion).\(osv.minorVersion).\(osv.patchVersion) UPnP/1.0 EavesSparrow/1.0"

        // 果多手机版只扫固定端口列表；随机端口/非列表端口会永远搜不到 → 迁移到本 App 首选固定端口
        if (s.castReceiveEnabled || s.nvaEnabled || s.guoduoEnabled)
            && (s.port == 0 || !Self.phoneCastPorts.contains(s.port)) {
            let old = s.port
            store.update { $0.port = Self.preferredCastPort }
            settings = store.settings
            s = store.settings
            Log.shared.info("cast port migrated \(old) → \(s.port) (phone DLNA fixed-port scan)")
        }

        let gena = GENAEventPump()
        let engine = makeEngine()
        let core = DLNACore()
        let nvaManager = NVAManager()
        let router = Router(core: core, gena: gena, friendlyName: s.friendlyName, uuid: s.uuid, serverHeader: serverHeader)
        router.nvaEnabled = s.nvaEnabled
        router.nva = s.nvaEnabled ? nvaManager : nil
        let lvguoReady = PluginStore.shared.isInstalled(.lvguoCore)
        let guoduoSvc: GuoDuoService? = (s.guoduoEnabled && lvguoReady)
            ? GuoDuoService(tvID: s.uuid, tvName: s.friendlyName, dlna: core) : nil
        router.guoduo = guoduoSvc
        router.onCastForward = { [weak core] action, url, title in
            guard let core = core else { return }
            switch action {
            case "load":
                Task { await core.playFromUI(url: url, title: title.isEmpty ? "Cast" : title) }
            case "stop":
                Task { _ = await core.handle(service: "AVTransport", action: "Stop", params: [:]) }
            default:
                break
            }
        }
        router.onSaveSettings = { json in
            let sem = DispatchSemaphore(value: 0)
            var result = (false, "not available")
            DispatchQueue.main.async {
                result = AppModel.shared.applySettingsJSON(json)
                sem.signal()
            }
            sem.wait()
            return result
        }
        router.onFileReceived = { [weak self] url in
            DispatchQueue.main.async {
                var sz: Int64 = 0
                if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                   let n = attrs[.size] as? Int64 { sz = n }
                self?.receiveFile(from: L.t("网页", "Web"), url: url, size: sz, source: "web")
                Notifier.notify(title: AppIdentity.name,
                                body: L.t("收到文件：\(url.lastPathComponent) → 下载/檐雀/",
                                          "File received: \(url.lastPathComponent) → Inbox"), target: .inbox)
            }
        }
        router.onMessage = { [weak self] text in
            DispatchQueue.main.async {
                self?.receiveMessage(from: L.t("网页", "Web"), text: text, source: "web")
            }
        }
        let http = HTTPServer(serverHeader: serverHeader) { req in router.handle(req) }

        var started = false
        var lastError: Error?
        var candidates: [UInt16] = []
        if s.port != 0 { candidates.append(s.port) }
        candidates += Self.phoneCastPorts
        candidates.append(0)
        for cand in candidates {
            do {
                try http.start(preferredPort: cand)
                started = true
                if cand != s.port {
                    let oldPort = s.port
                    store.update { $0.port = cand }
                    settings = store.settings
                    Log.shared.info("port changed \(oldPort) → \(cand) (saved; phone DLNA fixed-port scan)")
                    Notifier.notify(title: AppIdentity.name,
                                    body: oldPort == 0
                                        ? L.t("已使用固定投屏端口 \(cand)", "Using fixed cast port \(cand)")
                                        : L.t("端口 \(oldPort) 被占用，已改用 \(cand)", "Port \(oldPort) is busy — switched to \(cand)"), target: .cast)
                }
                break
            } catch {
                lastError = error
            }
        }
        if !started {
            let error = lastError ?? NSError(domain: "cast", code: -1)
            Log.shared.error("HTTP server failed on all ports: \(error)")
            addressText = L.t("启动失败: ", "Failed to start: ") + "\(error)"
            Notifier.notify(title: AppIdentity.name, body: L.t("服务启动失败: ", "Failed to start: ") + "\(error)", target: .cast)
            return
        }

        _ = UserScripts.dir   // make sure ~/Library/Application Support/EavesSparrow/Cast/scripts exists
        CastTrustStore.shared.pairHTTPPort = http.port


        let ssdp = SSDPService(uuid: s.uuid, httpPort: http.port, server: serverHeader, nvaEnabled: s.nvaEnabled)
        ssdp.start()

        wireEngine(engine, core: core)
        attachPhotoCallbacks(engine)
        if s.nvaEnabled {
            nvaManager.start(core: core)
            Task {
                await core.setNVAHooks(
                    onTransport: { state in
                        DispatchQueue.global().async { nvaManager.onTransportChange(state) }
                    },
                    onProgress: { pos, dur in
                        DispatchQueue.global().async { nvaManager.onProgress(position: pos, duration: dur) }
                    }
                )
            }
        }
        Task { await gena.setSnapshotProvider { service in await core.snapshot(service: service) } }
        Task {
            await core.setHandlers(
                onChange: { _, values in
                    Task { await gena.note(changes: values) }
                },
                onDisplay: { np in
                    DispatchQueue.main.async { AppModel.shared.updateNowPlaying(np) }
                }
            )
            await core.attach(engine: engine, defaultVolume: s.defaultVolume)
            await core.setCastMediaHandler { uri, meta, title in
                Task { @MainActor in AppModel.shared.noteCastMedia(uri: uri, meta: meta, title: title) }
                PhotoCache.shared.enqueue(uri: uri, meta: meta, onAdded: { local in
                    Task { @MainActor in AppModel.shared.photoCached(local) }
                }, onFailed: { failedURI in
                    Task { @MainActor in AppModel.shared.photoCacheFailed(failedURI) }
                })
            }
        }
        engine.start()

        self.http = http
        self.ssdp = ssdp
        self.engine = engine
        self.core = core
        self.gena = gena
        self.nva = s.nvaEnabled ? nvaManager : nil
        self.guoduoSvc = guoduoSvc
        if let g = guoduoSvc {
            let port = http.port
            Task { await g.start(httpPort: port) }
            refreshGuoduoAccount()
        } else if s.castReceiveEnabled && s.guoduoEnabled && !lvguoReady {
            // 统一开关开着但取流核心未装：自动后台安装，基础 NVA 投屏已可用
            ensureLvguoCoreForCast()
        }
        isRunning = true

        let ips = getIPv4Interfaces().map { $0.ip }
        httpPort = http.port
        addressText = "\(ips.isEmpty ? "127.0.0.1" : ips.joined(separator: "/")):\(http.port) · DLNA"
        Log.shared.info("EavesSparrow cast started http=\(http.port) name=\(s.friendlyName) player=\(s.player)")

        if s.castEnabled { startCastIfNeeded() }
        if s.castPlusEnabled { startCastPlusIfNeeded() }
        if s.localSendEnabled { startLocalSendIfNeeded() }

        // dev/test hook: MACASTSWIFT_DEBUG=openmessages → show the messages window shortly after launch
        if ProcessInfo.processInfo.environment["MACASTSWIFT_DEBUG"] == "openmessages" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MessageWindowController.shared.show() }
        }

        // dev/test hook: MACASTSWIFT_DEBUG=sendfiles:<device alias>:<path> → send a file after discovery
        if let dbg = ProcessInfo.processInfo.environment["MACASTSWIFT_DEBUG"], dbg.hasPrefix("sendfiles:") {
            let parts = dbg.components(separatedBy: ":")
            if parts.count >= 3 {
                let targetAlias = parts[1]
                let path = parts[2...].joined(separator: ":")
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self = self, let dev = self.localSendDevices.first(where: { $0.alias == targetAlias }) else {
                        Log.shared.info("debug sendfiles: device \(targetAlias) not found (have \(self?.localSendDevices.map { $0.alias } ?? []))")
                        return
                    }
                    self.sendFiles(path.components(separatedBy: ";").map { URL(fileURLWithPath: $0) }, to: dev)
                }
            }
        }

        // dev/test hook: MACASTSWIFT_DEBUG=sendmsg:<device alias>:<text> → send a LocalSend message after discovery
        if let dbg = ProcessInfo.processInfo.environment["MACASTSWIFT_DEBUG"], dbg.hasPrefix("sendmsg:") {
            let parts = dbg.components(separatedBy: ":")
            if parts.count >= 3 {
                let targetAlias = parts[1]
                let text = parts[2...].joined(separator: ":")
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self = self, let dev = self.localSendDevices.first(where: { $0.alias == targetAlias }) else {
                        Log.shared.info("debug sendmsg: device \(targetAlias) not found (have \(self?.localSendDevices.map { $0.alias } ?? []))")
                        return
                    }
                    self.sendMessage(text, to: dev) { ok, err in
                        Log.shared.info("debug sendmsg → \(targetAlias) ok=\(ok) err=\(err)")
                    }
                }
            }
        }

        // Test hooks: MACASTSWIFT_DEBUG=playlive<N>,softreload<seconds>,forceifacecheck
        if let dbg = ProcessInfo.processInfo.environment["MACASTSWIFT_DEBUG"] {
            for cmd in dbg.split(separator: ",").map(String.init) {
                if cmd.hasPrefix("playlive") {
                    let idx = Int(cmd.dropFirst("playlive".count)) ?? 0
                    let chs = LiveService.shared.channels
                    if idx >= 0 && idx < chs.count {
                        let ch = chs[idx]
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.playLive(ch) }
                    }
                } else if cmd.hasPrefix("softreload") {
                    let delay = Double(cmd.dropFirst("softreload".count)) ?? 2
                    Log.shared.info("debug: softreload in \(delay)s")
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.softReloadEngine() }
                } else if cmd == "forceifacecheck" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                        Log.shared.info("debug: forceifacecheck")
                        self?.ssdp?.debugForceInterfaceCheck()
                    }
                } else if cmd == "phototest" {
                    // timeline for the cast-photo slideshow test: prev at +7s, auto on at +9s, off at +27s
                    DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
                        Log.shared.info("debug: phototest prev")
                        self?.photoStep(-1)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in
                        Log.shared.info("debug: phototest auto ON")
                        self?.togglePhotoAuto()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 27) { [weak self] in
                        Log.shared.info("debug: phototest auto OFF")
                        self?.togglePhotoAuto()
                    }
                } else if cmd == "notifytest" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        Log.shared.info("debug: notifytest")
                        Notifier.notify(title: AppIdentity.name, body: L.t("测试通知：投屏服务运行中", "Test notification: casting service is running"), target: .cast)
                    }
                }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        ssdp?.stop()
        castService.stop()
        castPort = 0
        CastPlusService.shared.stop()
        endAudio()
        stopLocalSend()
        nva?.stop()
        nva = nil
        if let g = guoduoSvc { Task { await g.stop() } }
        guoduoSvc = nil
        engine?.onEvent = nil
        engine?.shutdown()
        http?.stop()
        ssdp = nil
        engine = nil
        http = nil
        core = nil
        gena = nil
        isRunning = false
        nowPlaying = nil
        photoMode = false
        stopPhotoTimer()
        syncPhotoHUD()
        Log.shared.info("EavesSparrow cast stopped")
    }

    func toggle() {
        if isRunning { stop() } else { start() }
    }

    /// Quit from the menu bar button: synchronous cleanup (byebye + mpv quit) then hard exit.
    /// NSApp.terminate(nil) from inside the MenuBarExtra popover does not reliably exit,
    /// so the menu uses this directly; applicationWillTerminate covers the other quit paths.
    func quitNow() -> Never {
        Log.shared.info("quit requested from menu")
        stopSync()
        exit(0)
    }

    /// Fast, synchronous teardown used from signal handlers before exit(0).
    func stopSync() {
        ssdp?.stop()
        castService.stop()
        endAudio()
        CastPlusService.shared.stopSync()
        stopLocalSend()
        nva?.stop()
        engine?.shutdownSync()
        http?.stop()
        httpPort = 0
        Log.shared.info("EavesSparrow cast stopSync done")
    }

    // MARK: - Google Cast (external Go cast-receiver)

    private func startCastIfNeeded() {
        guard store.settings.castEnabled, let http = http else { return }
        guard CastService.resolveBinary() != nil else {
            // cast-receiver 插件未安装 → 复位开关（用户可在 设置 → 投屏 里点一下载）
            store.update { $0.castEnabled = false }
            settings = store.settings
            Log.shared.info("Google Cast: cast-receiver plugin not installed → castEnabled reset to false")
            return
        }
        castService.start(name: settings.friendlyName,
                          id: settings.uuid,
                          forwardURL: "http://127.0.0.1:\(http.port)/cast-forward")
        castPort = castService.port
    }

    func setCast(_ on: Bool) {
        guard on != store.settings.castEnabled else { return }
        store.update { $0.castEnabled = on }
        settings = store.settings
        if on {
            if CastService.resolveBinary() == nil {
                Notifier.notify(title: AppIdentity.name,
                                body: L.t("Google Cast 接收器插件未安装（设置 → 投屏 → 协议 → 下载并启用）",
                                          "Google Cast receiver plugin is not installed (Settings → Cast → Protocols → Download)"), target: .cast)
                Log.shared.info("Google Cast: cast-receiver plugin not installed (download it in Settings → Cast)")
                store.update { $0.castEnabled = false }
                settings = store.settings
                return
            }
            startCastIfNeeded()
        } else {
            castService.stop()
            castPort = 0
        }
    }

    // MARK: - Cast+（华为鸿蒙无线投屏，插件）

    private func startCastPlusIfNeeded() {
        guard store.settings.castPlusEnabled else { return }
        guard PluginStore.shared.isInstalled(.castplus) else {
            store.update { $0.castPlusEnabled = false }
            settings = store.settings
            Log.shared.info("Cast+: castplus plugin not installed → castPlusEnabled reset to false")
            return
        }
        CastPlusService.shared.startIfNeeded()
    }

    func castPlusPluginDidChange() {
        guard store.settings.castPlusEnabled else { return }
        CastPlusService.shared.stop(keepStatus: true)
        CastPlusService.shared.start()
    }

    func setCastPlus(_ on: Bool) {
        guard on != store.settings.castPlusEnabled else { return }
        store.update { $0.castPlusEnabled = on }
        settings = store.settings
        if on {
            if !PluginStore.shared.isInstalled(.castplus) {
                Notifier.notify(title: AppIdentity.name,
                                body: L.t("Cast+ 插件未安装（设置 → 投屏 → 下载并启用）",
                                          "Cast+ plugin is not installed (Settings → Cast → Download & Enable)"))
                store.update { $0.castPlusEnabled = false }
                settings = store.settings
                return
            }
            CastPlusService.shared.start()
        } else {
            CastPlusService.shared.stop()
        }
    }

    func setCastPlusViewMode(_ id: String) {
        guard id != store.settings.castPlusViewMode else { return }
        store.update { $0.castPlusViewMode = id }
        settings = store.settings
        if store.settings.castPlusEnabled {
            CastPlusService.shared.stop(keepStatus: true)
            CastPlusService.shared.start()
        }
    }

    func setCastPlusMirrorControl(_ on: Bool) {
        guard on != store.settings.castPlusMirrorControl else { return }
        store.update { $0.castPlusMirrorControl = on }
        settings = store.settings
        if store.settings.castPlusEnabled {
            CastPlusService.shared.stop(keepStatus: true)
            CastPlusService.shared.start()
        }
    }

    func setCastPlusProfile(_ id: String) {
        guard id != store.settings.castPlusProfile else { return }
        store.update { $0.castPlusProfile = id }
        settings = store.settings
        if store.settings.castPlusEnabled {
            CastPlusService.shared.stop(keepStatus: true)
            CastPlusService.shared.start()
        }
    }

    // MARK: - 消息（LocalSend 文字消息 / 网页「发消息到电脑」）

    private var messagesFile: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/EavesSparrow/Cast/messages.json")
    }

    private static func loadStoredMessages() -> [ReceivedMessage] {
        let f = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/EavesSparrow/Cast/messages.json")
        guard let d = try? Data(contentsOf: f),
              let arr = try? JSONDecoder().decode([ReceivedMessage].self, from: d) else { return [] }
        return Array(arr.suffix(100))
    }

    private func saveMessages() {
        do {
            try FileManager.default.createDirectory(at: messagesFile.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(messages)
            try data.write(to: messagesFile, options: .atomic)
        } catch {
            Log.shared.error("messages save failed: \(error.localizedDescription)")
        }
    }

    /// 收到（或已发送）的文件也进聊天记录：消息窗口里显示文件卡片，可「打开 / 访达」。
    func receiveFile(from: String, url: URL, size: Int64, source: String) {
        messages.append(ReceivedMessage(id: UUID(), from: from, text: url.lastPathComponent,
                                        source: source, at: Date(),
                                        kind: "file", filePath: url.path, fileSize: size))
        if messages.count > 100 { messages.removeFirst(messages.count - 100) }
        saveMessages()
        Log.shared.info("file message: \(url.lastPathComponent) (\(size) B) from=\(from) source=\(source)")
        // 收到文件：弹出消息窗口（文件卡片可「打开 / 访达」）
        MessageWindowController.shared.show()
        // [eavesparrow] 收到的文件也放进搁架（与 T1 扫码网页传同一落点）
        if let bookmark = try? Bookmark(url: url).data {
            ShelfStateViewModel.shared.add([ShelfItem(kind: .file(bookmark: bookmark), isTemporary: false)])
        }
    }

    func receiveMessage(from: String, text: String, source: String) {
        messages.append(ReceivedMessage(id: UUID(), from: from, text: text, source: source, at: Date()))
        if messages.count > 100 { messages.removeFirst(messages.count - 100) }
        saveMessages()
        Log.shared.info("message received from=\(from) source=\(source) chars=\(text.count)")
        let preview = text.count > 200 ? String(text.prefix(200)) + "…" : text
        Notifier.notify(title: AppIdentity.name + " · " + L.t("来自 \(from) 的消息", "Message from \(from)"),
                        body: preview, target: .messages)
        MessageWindowController.shared.show()
    }

    func clearMessages() {
        messages.removeAll()
        saveMessages()
    }

    func refreshLocalSendDevices() {
        localSend?.refreshDevices()
    }

    /// 用户点「发送」时调用：确保 LocalSend 服务在跑（发现设备 / 发送都需要），并立刻多播一次。
    func ensureLocalSendReady() {
        if !store.settings.localSendEnabled {
            setLocalSend(true)
            if isRunning { startLocalSendIfNeeded() }
        }
        refreshLocalSendDevices()
    }

    /// 发送文件给选中的 LocalSend 设备（手机 LocalSend / 另一台幕投）。
    func sendFiles(_ urls: [URL], to device: LSDevice, showMessagesWindow: Bool = true) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else {
            fileSendStatus = L.t("文件不存在", "File not found")
            return
        }
        guard let svc = localSend else {
            fileSendStatus = L.t("文件传送（LocalSend）未开启", "LocalSend is off")
            return
        }
        let names = existing.map { $0.lastPathComponent }
        fileSendStatus = L.t("正在发送 \(names.count) 个文件…", "Sending \(names.count) file(s)…")
        Log.shared.info("send files → \(device.alias): \(names.joined(separator: ", "))")
        svc.sendFiles(existing, to: device, progress: { [weak self] idx, sent, total in
            let pct = total > 0 ? Int(Double(sent) / Double(total) * 100) : 0
            let done = min(idx + 1, names.count)
            self?.fileSendStatus = L.t("发送中 \(done)/\(names.count) · \(pct)%",
                                       "Sending \(done)/\(names.count) · \(pct)%")
        }) { [weak self] ok, err in
            guard let self = self else { return }
            if ok {
                self.fileSendStatus = L.t("已发送 \(names.count) 个文件 ✓", "Sent \(names.count) file(s) ✓")
                Log.shared.info("files sent → \(device.alias): \(names.joined(separator: ", "))")
                for u in existing {
                    var sz: Int64 = 0
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: u.path),
                       let n = attrs[.size] as? Int64 { sz = n }
                    self.messages.append(ReceivedMessage(id: UUID(),
                                                         from: L.t("我 → \(device.alias)", "Me → \(device.alias)"),
                                                         text: u.lastPathComponent, source: "localsend-sent",
                                                         outgoing: true, at: Date(),
                                                         kind: "file", filePath: u.path, fileSize: sz))
                }
                if self.messages.count > 100 { self.messages.removeFirst(self.messages.count - 100) }
                self.saveMessages()
                // 发送文件：弹出消息窗口（文件卡片可「打开 / 访达」）；文件架快捷发送时不抢焦点
                if showMessagesWindow { MessageWindowController.shared.show() }
                Notifier.notify(title: AppIdentity.name,
                                body: L.t("已发送 \(names.count) 个文件到 \(device.alias)",
                                          "Sent \(names.count) file(s) to \(device.alias)"), target: .messages)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    if self?.fileSendStatus?.contains("已发送") == true { self?.fileSendStatus = nil }
                }
            } else {
                self.fileSendStatus = L.t("发送失败：", "Send failed: ") + err
                Log.shared.error("files send failed → \(device.alias): \(err)")
            }
        }
    }

    /// 反向发消息：把文字发给选中的 LocalSend 设备（手机 LocalSend / 简传）。
    func sendMessage(_ text: String, to device: LSDevice, completion: @escaping (Bool, String) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { completion(false, ""); return }
        guard let svc = localSend else {
            completion(false, L.t("文件传送（LocalSend）未开启", "LocalSend is off"))
            return
        }
        svc.sendMessage(text: trimmed, to: device) { [weak self] ok, err in
            guard let self = self else { return }
            if ok {
                self.messages.append(ReceivedMessage(id: UUID(),
                                                     from: L.t("我 → \(device.alias)", "Me → \(device.alias)"),
                                                     text: trimmed, source: "localsend-sent", outgoing: true,
                                                     at: Date()))
                if self.messages.count > 100 { self.messages.removeFirst(self.messages.count - 100) }
                self.saveMessages()
                Log.shared.info("message sent → \(device.alias) (\(device.ip):\(device.port)) chars=\(trimmed.count)")
                completion(true, "")
            } else {
                completion(false, err)
            }
        }
    }

    // MARK: - 文件传送（LocalSend 兼容接收 + 网页上传）

    /// 手机浏览器上传页地址（示例 http://192.168.0.114:49152/files）。
    var webUploadURL: String {
        guard isRunning, httpPort > 0 else { return "" }
        let hostPart = addressText.components(separatedBy: " · ").first ?? addressText
        let ipPort = hostPart.split(separator: ":").first.map(String.init) ?? hostPart
        let fallback = ipPort.split(separator: "/").first.map(String.init) ?? ipPort
        // 优先使用与「扫码网页传」相同的局域网 IP 选择逻辑（跳过 utun/Tailscale/FlClash/198.18 等虚拟网卡）
        let ip = TransferSession.lanIPv4Address() ?? fallback
        guard !ip.isEmpty else { return "" }
        return "http://\(ip):\(httpPort)/files"
    }

    private func startLocalSendIfNeeded() {
        guard store.settings.localSendEnabled, localSend == nil else { return }
        let svc = LocalSendService(alias: settings.friendlyName, fingerprint: settings.uuid)
        svc.onFilesReceived = { count, bytes, from in
            let mb = String(format: "%.1f", Double(bytes) / 1_048_576.0)
            Notifier.notify(title: AppIdentity.name,
                            body: L.t("收到 \(count) 个文件（\(from)，\(mb) MB）→ 下载/檐雀/",
                                      "Received \(count) file(s) from \(from), \(mb) MB → Inbox"), target: .inbox)
        }
        svc.onIncoming = { from, n in
            Log.shared.info("LocalSend: incoming \(n) file(s) from \(from)")
        }
        svc.onMessage = { [weak self] from, text in
            self?.receiveMessage(from: from, text: text, source: "localsend")
        }
        svc.onFileReceived = { [weak self] from, url, size in
            self?.receiveFile(from: from, url: url, size: size, source: "localsend")
        }
        svc.onDevicesChanged = { [weak self] list in
            guard let self = self else { return }
            // Hide peers that live on this same Mac (e.g. 幕投 App still running with its own LocalSend instance):
            // same-host IPs are never useful send targets and show the laptop's own name twice in the picker.
            let localIPs = Set(getIPv4Interfaces(includeTunnels: true).map { $0.ip })
            let others = list.filter { !localIPs.contains($0.ip) && $0.ip != "127.0.0.1" && $0.ip != "::1" }
            let sig = { (l: [LSDevice]) in l.map { "\($0.id)|\($0.alias)|\($0.ip):\($0.port)/\($0.proto)" }.joined(separator: ";") }
            let changed = sig(others) != sig(self.localSendDevices)
            self.localSendDevices = others
            if changed {
                Log.shared.info("LocalSend: devices → [\(others.map { "\($0.alias)@\($0.ip):\($0.port)/\($0.proto)" }.joined(separator: ", "))]")
            }
        }
        svc.start()
        localSend = svc
        localSendRunning = true
        localSendPort = svc.port
    }

    private func stopLocalSend() {
        localSend?.stop()
        localSend = nil
        localSendRunning = false
        localSendPort = 0
    }

    func setLocalSend(_ on: Bool) {
        guard on != store.settings.localSendEnabled else { return }
        store.update { $0.localSendEnabled = on }
        settings = store.settings
        Log.shared.info("LocalSend → \(on)")
        if on {
            if isRunning { startLocalSendIfNeeded() }
        } else {
            stopLocalSend()
        }
    }

    /// NVA (哔哩必连) adds a NirvanaControl service to the device description → restart the server.
    /// 统一投屏开关：果多 / 云视听小电视（NVA + GuoDuo）。
    /// 打开后基础 NVA 立即生效；取流核心插件缺失时后台自动安装，失败不影响基础投屏。
    func setCastReceive(_ on: Bool) {
        store.update {
            $0.castReceiveEnabled = on
            $0.nvaEnabled = on
            $0.guoduoEnabled = on
        }
        settings = store.settings
        Log.shared.info("Cast receive (NVA+GuoDuo) → \(on)")
        if on { ensureLvguoCoreForCast() }
        if isRunning { stop(); start() }
        if !on { guoduoAccountName = "" }
    }

    /// 取流核心插件安装/卸载后：重启投屏服务（GuoDuo 依赖它；NVA 基础投屏始终可用）。
    func castPluginDidChange() {
        settings = store.settings
        Log.shared.info("cast plugin changed; restarting cast services")
        if isRunning { stop(); start() }
    }

    /// 缺 lvguo-core 时自动安装（不阻塞基础投屏）。
    func ensureLvguoCoreForCast() {
        guard !PluginStore.shared.isInstalled(.lvguoCore) else { return }
        let inst = PluginInstaller.shared
        switch inst.state(.lvguoCore) {
        case .downloading, .installing: return
        default: break
        }
        inst.clearFailure(.lvguoCore)
        Task { @MainActor in
            await inst.install(.lvguoCore)
        }
    }

    func setNVA(_ on: Bool) {
        guard on != store.settings.nvaEnabled else { return }
        store.update {
            $0.nvaEnabled = on
            $0.castReceiveEnabled = on || $0.guoduoEnabled
        }
        settings = store.settings
        Log.shared.info("NVA → \(on)")
        if isRunning { stop(); start() }
    }

    /// GuoDuo TV protocol (果多手机版「投到电视」/遥控)。取流核心 lvguo-core 是可选的「lvguo-core」插件，
    /// 由设置页的插件行（PluginInstaller）下载/安装/移除；这里只管协议开关。
    func setGuoduo(_ on: Bool) {
        guard on != store.settings.guoduoEnabled else { return }
        store.update {
            $0.guoduoEnabled = on
            if on { $0.nvaEnabled = true }   // 果多/B站投屏搜索需要 NVA（云视听小电视）广告
            $0.castReceiveEnabled = $0.nvaEnabled || on
        }
        settings = store.settings
        Log.shared.info("GuoDuo protocol → \(on)")
        if on { ensureLvguoCoreForCast() }
        if isRunning { stop(); start() }
        if !on { guoduoAccountName = "" }
    }

    // MARK: - GuoDuo account (QR sign-in from the 果多 phone app)

    func refreshGuoduoAccount() {
        Task { [weak self] in
            guard let self, let svc = self.guoduoSvc else { await MainActor.run { self?.guoduoAccountName = "" }; return }
            let info = await svc.accountInfo()
            await MainActor.run {
                self.guoduoAccountName = info.loggedIn ? (info.name.isEmpty ? L.t("已登录", "Signed in") : info.name) : ""
            }
        }
    }

    func guoduoLoginQRStart() async -> GuoDuoService.LoginQR? {
        await guoduoSvc?.loginQRStart()
    }

    func guoduoLoginQRPoll(token: String) async -> (state: String, accountId: String) {
        if let svc = guoduoSvc {
            return await svc.loginQRPoll(token: token)
        }
        return ("canceled", "")
    }

    func guoduoLogout() async {
        await guoduoSvc?.logoutAccount()
        await MainActor.run { self.guoduoAccountName = "" }
    }

    // MARK: - settings mutations

    func applyName(_ newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != store.settings.friendlyName else { return }
        store.update { $0.friendlyName = trimmed }
        settings = store.settings
        friendlyName = trimmed
        if isRunning { stop(); start() }
    }

    /// Both ontop and hwdec are engine launch options → hot reload (keeps playing from position).
    func setOntop(_ on: Bool) {
        store.update { $0.ontop = on }
        settings = store.settings
        if isRunning { softReloadEngine() }
    }

    func setHwdec(_ on: Bool) {
        store.update { $0.hwdecEnabled = on }
        settings = store.settings
        if isRunning { softReloadEngine() }
    }

    func setForceDedicatedGPU(_ on: Bool) {
        store.update { $0.forceDedicatedGPU = on }
        settings = store.settings
        if isRunning { softReloadEngine() }
    }

    /// Finder → the config directory (settings.json, live.m3u8, macast.ass, watch_later…).
    func openConfigDirectory() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Cast", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func setDefaultVolume(_ v: Int) {
        let c = max(0, min(100, v))
        store.update { $0.defaultVolume = c }
        settings = store.settings
        if let core = core {
            Task { _ = await core.handle(service: "RenderingControl", action: "SetVolume",
                                         params: ["DesiredVolume": String(c)]) }
        }
    }

    /// Switch player backend at runtime: swap the engine without touching HTTP/SSDP.
    func setPlayer(_ kind: PlayerKind) {
        guard kind != playerKind else { return }
        store.update { $0.player = kind.rawValue }
        settings = store.settings
        playerKind = kind
        Log.shared.info("player → \(kind.rawValue)")
        softReloadEngine()
    }

    func setWebAutoCopy(_ on: Bool) {
        store.update { $0.webAutoCopy = on }
        settings = store.settings
    }

    /// Apply a full settings JSON from the web admin (POST / save-launch-param).
    /// Same semantics as Macast's `Setting.restart()`: save + restart the service.
    func applySettingsJSON(_ json: String) -> (Bool, String) {
        guard let data = json.data(using: .utf8),
              let new = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            Log.shared.error("web admin: settings JSON decode failed")
            return (false, "json format error")
        }
        store.replace(new)
        settings = store.settings
        friendlyName = settings.friendlyName
        playerKind = PlayerKind(rawValue: settings.player) ?? playerKind
        Log.shared.info("web admin: settings replaced (player=\(settings.player) port=\(settings.port))")
        if isRunning { stop(); start() } else { start() }
        return (true, "success")
    }

    // MARK: - settings page completion (2026-12-20)

    /// HTTP port: 0 = auto (system-assigned), otherwise a fixed port.
    func setPort(_ port: UInt16) {
        let v: UInt16 = port == 0 ? 0 : max(1024, port)
        guard v != store.settings.port else { return }
        store.update { $0.port = v }
        settings = store.settings
        Log.shared.info("port → \(v == 0 ? "auto" : String(v))")
        if isRunning { stop(); start() }
    }

    /// 启动后是否自动开始接收投屏（关闭 = 只驻留菜单栏图标，手动点「开始投屏」）。
    func setAutoStartCast(_ on: Bool) {
        store.update { $0.autoStartCast = on }
        settings = store.settings
        Log.shared.info("autoStartCast → \(on)")
    }

    func setStartAtLogin(_ on: Bool) {
        store.update { $0.startAtLogin = on }
        settings = store.settings
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            Log.shared.info("login item \(on ? "registered" : "unregistered") status=\(SMAppService.mainApp.status.rawValue)")
        } catch {
            Log.shared.error("login item \(on ? "register" : "unregister") failed: \(error.localizedDescription)")
        }
    }

    /// App appearance: system (nil → follows macOS) / light (aqua) / dark (darkAqua).
    /// Applied to NSApp so every window (settings, popover, player HUD) follows the choice.
    func applyAppearance(_ value: String? = nil) {
        let a = value ?? store.settings.appearance
        switch a {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
        Log.shared.info("appearance → \(a) (NSApp.appearance=\(NSApp.appearance?.name.rawValue ?? "system"))")
    }

    func setAppearance(_ value: String) {
        store.update { $0.appearance = value }
        settings = store.settings
        applyAppearance(value)
    }

    func setMenuBarIconStyle(_ style: String) {
        store.update { $0.menuBarIconStyle = style }
        settings = store.settings
        // [eavesparrow] StatusBarController not migrated
    }

    func setLanguage(_ lang: String) {
        store.update { $0.language = lang }
        settings = store.settings
        Log.shared.info("language → \(lang) (effective \(L.current))")
    }

    func setPlayerWindowSize(_ size: String) {
        store.update { $0.playerWindowSize = size }
        settings = store.settings
        applyWindowPreferences()
    }

    func setPlayerWindowPosition(_ pos: String) {
        store.update { $0.playerWindowPosition = pos }
        settings = store.settings
        applyWindowPreferences()
    }

    private func applyWindowPreferences() {
        if let e = engine as? LibMPVEngine { e.applyWindowPreferences(); return }
        // external mpv takes --geometry/--autofit as launch args → reload to apply
        if let e = engine as? MPVProcessEngine, e.backend == .mpv, isRunning { softReloadEngine() }
    }

    func setMpvPath(_ path: String) {
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard p != store.settings.mpvPath else { return }
        store.update { $0.mpvPath = p }
        settings = store.settings
        if isRunning, playerKind == .mpv { softReloadEngine() }
    }

    /// SSDP 网卡白/黑名单（接口名，例如 "utun3"）。
    func setInterfaceFilters(blocked: [String], additional: [String]) {
        let b = blocked.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let a = additional.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard b != store.settings.blockedInterfaces || a != store.settings.additionalInterfaces else { return }
        store.update { $0.blockedInterfaces = b; $0.additionalInterfaces = a }
        settings = store.settings
        Log.shared.info("interfaces blocked=\(b) additional=\(a) (restart cast receiver to apply)")
    }

    // MARK: - live playlist

    // MARK: - Live TV (live plugin)

    /// 电视直播（live 插件）。开启后灵动岛才显示「电视直播」下拉与菜单栏入口。
    func setLive(_ on: Bool) {
        guard on != store.settings.liveEnabled else { return }
        store.update { $0.liveEnabled = on }
        settings = store.settings
        Log.shared.info("Live TV → \(on)")
        if on {
            let live = LiveService.shared
            live.loadChannels()
            if live.channels.isEmpty && live.cliAvailable && !live.updating {
                live.runUpdate()
            }
        }
    }

    func setLiveAutoUpdate(_ on: Bool) {
        guard on != store.settings.liveAutoUpdate else { return }
        store.update { $0.liveAutoUpdate = on }
        settings = store.settings
        Log.shared.info("live auto update → \(on)")
    }

    func setLiveAutoDiscover(_ on: Bool) {
        guard on != store.settings.liveAutoDiscover else { return }
        store.update { $0.liveAutoDiscover = on }
        settings = store.settings
        Log.shared.info("live auto discover → \(on)")
        if on {
            let live = LiveService.shared
            if live.cliAvailable && !live.discovering && !live.updating && live.discoverDue() {
                live.discoverNow()
            }
        }
    }

    func playLive(_ ch: LiveChannel, sourceIndex: Int = 0) {
        guard let core = core else { return }
        let url: String?
        if sourceIndex >= 0 && sourceIndex < ch.sources.count {
            url = ch.sources[sourceIndex].url
        } else {
            url = ch.bestURL
        }
        guard let url, !url.isEmpty else { return }
        liveRetryTried.remove(url)      // a fresh pick may retry once again if the stream hiccups
        Log.shared.info("live channel play: \(ch.name) \(url)")
        Task { await core.playFromUI(url: url, title: ch.name) }
    }

    /// Live streams are flaky: when the engine reports an error for the live channel that is
    /// currently selected, try loading it once more after a short pause (one retry per pick).
    private var liveRetryTried: Set<String> = []
    private var liveRetrying = false
    func retryLiveIfNeeded() {
        // `nowPlaying` is nil once the error flipped the transport to STOPPED → fall back to the
        // last item reported by the core.
        let curURL = nowPlaying?.url ?? lastPlayedURL
        guard !liveRetrying, let core = core,
              let ch = LiveService.shared.channels.first(where: { $0.allURLs.contains(curURL) }),
              let url = ch.bestURL ?? ch.sources.first?.url,
              !liveRetryTried.contains(url) else { return }
        liveRetryTried.insert(url)
        liveRetrying = true
        Log.shared.info("live stream error → retry once: \(ch.name)")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            liveRetrying = false
            await core.playFromUI(url: url, title: ch.name)
        }
    }

    // MARK: - playback controls (from menu bar)

    func togglePlayPause() {
        guard let core = core else { return }
        let transport = nowPlaying?.transport
        if transport == nil || transport == .stopped || transport == .noMediaPresent {
            // No active media in the engine (e.g. the mpv window was closed → mpv exited and went
            // idle): a bare AVTransport Play would only flip the state flag without any window.
            // Reload the last item instead so the player window comes back and playback continues.
            let url = nowPlaying?.url ?? lastPlayedURL
            let title = nowPlaying?.title ?? lastPlayedTitle
            guard !url.isEmpty else { return }
            Log.shared.info("togglePlayPause: no active media → reload \(url) (title=\(title))")
            Task { await core.playFromUI(url: url, title: title) }
            return
        }
        let action = (transport == .playing) ? "Pause" : "Play"
        Task { _ = await core.handle(service: "AVTransport", action: action, params: [:]) }
    }

    func stopPlayback() {
        guard let core = core else { return }
        Task { _ = await core.handle(service: "AVTransport", action: "Stop", params: [:]) }
    }

    func copyAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(addressText, forType: .string)
    }
}
