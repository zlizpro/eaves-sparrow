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
    @Published var liveChannels: [LiveChannel] = []
    @Published var castPort: UInt16 = 0
    @Published var airplayRunning = false
    @Published var localSendRunning = false
    @Published var localSendPort: UInt16 = 0
    @Published var messages: [ReceivedMessage] = []
    @Published var localSendDevices: [LSDevice] = []
    @Published var fileSendStatus: String?
    @Published var uxplayAvailable = AirPlayService.isAvailable   // optional UxPlay component installed?
    @Published var uxplayInstalling = false
    @Published var uxplayInstallMessage: String?
    @Published var updateStatus: String?
    @Published var updateChecking = false
    // cast-photo local slideshow (see PhotoCache)
    @Published var photoMode = false      // current item is a cast photo
    @Published var photoIndex = 0
    @Published var photoCount = 0
    @Published var photoAuto = false
    // unified audio mode: DLNA audio items + AirPlay audio (via UxPlay -md/-ca files)
    @Published var audioMode = false
    @Published var audioSource = ""       // "dlna" | "airplay"
    @Published var audioTitle = ""
    @Published var audioArtist = ""
    @Published var audioAlbum = ""
    @Published var audioCover: NSImage?
    @Published var audioList: [AudioEntry] = []   // cached cast audio (chronological, newest last)
    @Published var audioIndex: Int = -1            // index in audioList of the current track
    private var airplayWatchTimer: Timer?
    private var lastAirplayMetaDate: Date?
    private var lastAirplayCoverDate: Date?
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
    private let airPlayService = AirPlayService()
    private var localSend: LocalSendService?
    private var nva: NVAManager?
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
        liveChannels = LivePlaylist.loadChannels()
        Log.shared.info("live channels loaded: \(liveChannels.count)")
        audioList = AudioCache.shared.list
    }

    // MARK: - engine factory

    private func makeEngine() -> PlaybackEngine {
        let s = store.settings
        let mpvPath = s.mpvPath.isEmpty ? nil : s.mpvPath
        switch PlayerKind(rawValue: s.player) ?? .mpv {
        case .embedded:
            return LibMPVEngine(ontop: s.ontop, hwdecEnabled: s.hwdecEnabled, forceDedicated: s.forceDedicatedGPU)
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
                Notifier.notify(title: AppIdentity.name, body: message)
                Task { @MainActor in AppModel.shared.retryLiveIfNeeded() }
            }
            Task { await core.ingest(ev) }
        }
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
            AudioWindowController.shared.show()
            if changed {
                Log.shared.info("audio mode → on source=\(audioSource) title=\(audioTitle) artist=\(audioArtist)")
            }
        } else {
            AudioWindowController.shared.hide()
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
        AudioWindowController.shared.hide()
        Log.shared.info("audio mode → off (was \(was))")
    }

    // AirPlay audio: UxPlay writes metadata text (-md) and cover art (-ca) files; poll them.
    private func startAirPlayWatch() {
        airplayWatchTimer?.invalidate()
        lastAirplayMetaDate = nil
        lastAirplayCoverDate = nil
        airplayWatchTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollAirPlayAudio() }
        }
    }

    private func stopAirPlayWatch() {
        airplayWatchTimer?.invalidate()
        airplayWatchTimer = nil
        lastAirplayMetaDate = nil
        lastAirplayCoverDate = nil
        if audioSource == "airplay" { endAudio() }
    }

    private func pollAirPlayAudio() {
        let fm = FileManager.default
        // metadata text
        if let a = try? fm.attributesOfItem(atPath: AirPlayService.metaPath),
           let mdate = a[.modificationDate] as? Date, mdate != lastAirplayMetaDate {
            lastAirplayMetaDate = mdate
            var text = String(decoding: (try? Data(contentsOf: URL(fileURLWithPath: AirPlayService.metaPath))) ?? Data(), as: UTF8.self)
            if let z = text.firstIndex(of: "\0") { text = String(text[..<z]) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty || text.hasPrefix("no data") {
                if audioSource == "airplay" { endAudio() }
            } else {
                var f: [String: String] = [:]
                for line in text.split(separator: "\n") {
                    if let r = line.firstIndex(of: ":") {
                        let k = line[..<r].trimmingCharacters(in: .whitespaces).lowercased()
                        let v = line[line.index(after: r)...].trimmingCharacters(in: .whitespaces)
                        if f[k] == nil || k == "title" || k == "artist" || k == "album" { f[k] = v }
                    }
                }
                let t = f["title"] ?? f["sort name"] ?? ""
                let art = f["artist"] ?? f["album artist"] ?? ""
                let alb = f["album"] ?? ""
                if !(t.isEmpty && art.isEmpty && alb.isEmpty) {
                    audioSource = "airplay"
                    audioTitle = t
                    audioArtist = art
                    audioAlbum = alb
                    if audioSource == "airplay" && !audioMode { audioCover = nil }
                    setAudioMode(true)
                    Log.shared.info("AirPlay audio metadata: title=\(t) artist=\(art) album=\(alb)")
                }
            }
        }
        // cover art image file (ignore UxPlay's 95-byte placeholder png)
        if let a = try? fm.attributesOfItem(atPath: AirPlayService.coverPath),
           let cdate = a[.modificationDate] as? Date, cdate != lastAirplayCoverDate {
            lastAirplayCoverDate = cdate
            if let raw = try? Data(contentsOf: URL(fileURLWithPath: AirPlayService.coverPath)),
               raw.count > 200, let img = NSImage(data: raw), audioSource == "airplay" {
                audioCover = img
            }
        }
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
        if !store.settings.autoStartCast {
            Log.shared.info("launch: autoStartCast=false → started idle (menu bar only); click 开始投屏 to receive")
            return
        }
        start()
    }

    func start() {
        guard !isRunning else { return }
        let s = store.settings
        // HTTP/UPnP header values must be US-ASCII: operatingSystemVersionString is localized
        // ("版本27.3（版号26C62）" on zh systems) and can make client UPnP parsers drop the reply.
        let osv = ProcessInfo.processInfo.operatingSystemVersion
        let serverHeader = "Darwin/\(osv.majorVersion).\(osv.minorVersion).\(osv.patchVersion) UPnP/1.0 MacastNext/0.3"

        let gena = GENAEventPump()
        let engine = makeEngine()
        let core = DLNACore()
        let nvaManager = NVAManager()
        let router = Router(core: core, gena: gena, friendlyName: s.friendlyName, uuid: s.uuid, serverHeader: serverHeader)
        router.nvaEnabled = s.nvaEnabled
        router.nva = s.nvaEnabled ? nvaManager : nil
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
                                body: L.t("收到文件：\(url.lastPathComponent) → 下载/幕投/",
                                          "File received: \(url.lastPathComponent) → Downloads/幕投/"))
            }
        }
        router.onMessage = { [weak self] text in
            DispatchQueue.main.async {
                self?.receiveMessage(from: L.t("网页", "Web"), text: text, source: "web")
            }
        }
        let http = HTTPServer(serverHeader: serverHeader) { req in router.handle(req) }

        do {
            try http.start(preferredPort: s.port)
        } catch {
            // Macast's AutoPortServer: a busy fixed port falls back to an automatic port and the
            // new port is written back to the settings.
            if s.port != 0 {
                Log.shared.error("HTTP server failed on fixed port \(s.port) (\(error)) → falling back to an automatic port")
                do {
                    try http.start(preferredPort: 0)
                } catch {
                    Log.shared.error("HTTP server failed: \(error)")
                    addressText = L.t("启动失败: ", "Failed to start: ") + "\(error)"
                    return
                }
                store.update { $0.port = http.port }
                settings = store.settings
                Log.shared.info("port changed \(s.port) → \(http.port) (saved)")
                Notifier.notify(title: AppIdentity.name,
                                body: L.t("端口 \(s.port) 被占用，已改用 \(http.port)", "Port \(s.port) is busy — switched to \(http.port)"))
            } else {
                Log.shared.error("HTTP server failed: \(error)")
                addressText = L.t("启动失败: ", "Failed to start: ") + "\(error)"
                Notifier.notify(title: AppIdentity.name, body: L.t("服务启动失败: ", "Failed to start: ") + "\(error)")
                return
            }
        }

        _ = UserScripts.dir   // make sure ~/Library/Application Support/Yanque/Cast/scripts exists

        let ssdp = SSDPService(uuid: s.uuid, httpPort: http.port, server: serverHeader)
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
        isRunning = true

        let ips = getIPv4Interfaces().map { $0.ip }
        addressText = "\(ips.isEmpty ? "127.0.0.1" : ips.joined(separator: "/")):\(http.port) · DLNA"
        Log.shared.info("MacastNext started http=\(http.port) name=\(s.friendlyName) player=\(s.player)")

        if s.castEnabled { startCastIfNeeded() }
        if s.airplayEnabled { startAirPlayIfNeeded() }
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

        // Auto check updates at launch (Macast's "Auto Check Updates").
        if s.autoCheckUpdate {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                self?.checkForUpdates()
            }
        }

        // Test hooks: MACASTSWIFT_DEBUG=playlive<N>,softreload<seconds>,forceifacecheck
        if let dbg = ProcessInfo.processInfo.environment["MACASTSWIFT_DEBUG"] {
            for cmd in dbg.split(separator: ",").map(String.init) {
                if cmd.hasPrefix("playlive") {
                    let idx = Int(cmd.dropFirst("playlive".count)) ?? 0
                    if idx >= 0 && idx < liveChannels.count {
                        let ch = liveChannels[idx]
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
                        Notifier.notify(title: AppIdentity.name, body: L.t("测试通知：投屏服务运行中", "Test notification: casting service is running"))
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
        airPlayService.stop()
        airplayRunning = false
        stopAirPlayWatch()
        endAudio()
        stopLocalSend()
        nva?.stop()
        nva = nil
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
        Log.shared.info("MacastNext stopped")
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
        airPlayService.stop()
        stopAirPlayWatch()
        endAudio()
        stopLocalSend()
        nva?.stop()
        engine?.shutdownSync()
        http?.stop()
        Log.shared.info("MacastNext stopSync done")
    }

    // MARK: - Google Cast (external Go cast-receiver)

    private func startCastIfNeeded() {
        guard store.settings.castEnabled, let http = http else { return }
        guard CastService.resolveBinary() != nil else {
            // builds without the cast-receiver binary (Intel) → reset the switch quietly
            store.update { $0.castEnabled = false }
            settings = store.settings
            Log.shared.info("Google Cast: cast-receiver not bundled in this build → castEnabled reset to false")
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
                // Intel build ships without the (arm64-only) Go cast-receiver binary
                Notifier.notify(title: AppIdentity.name,
                                body: L.t("此版本不包含 Google Cast 接收器（仅 DLNA / AirPlay / NVA / 文件传送可用）",
                                          "This build has no Google Cast receiver (DLNA / AirPlay / NVA / file transfer only)"))
                Log.shared.info("Google Cast: cast-receiver binary not bundled in this build")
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

    // MARK: - AirPlay (external UxPlay sidecar)

    private func startAirPlayIfNeeded() {
        uxplayAvailable = AirPlayService.isAvailable
        guard store.settings.airplayEnabled else { return }
        if AirPlayService.isAvailable {
            airPlayService.start(name: settings.friendlyName)
            airplayRunning = airPlayService.running
            if airplayRunning { startAirPlayWatch() }
        } else {
            airplayRunning = false
            // optional component missing → turn the switch back off quietly (install it from 设置 → 协议)
            store.update { $0.airplayEnabled = false }
            settings = store.settings
            Log.shared.info("AirPlay: UxPlay optional component not installed — airplayEnabled reset to false")
        }
    }

    /// Download + install the optional UxPlay component (设置 → 协议 → 安装 UxPlay).
    func installUxPlay() {
        guard AirPlayService.uxplaySupported else {
            uxplayInstallMessage = L.t("Intel 版不支持 UxPlay 组件，请直接用系统的「隔空播放接收器」",
                                       "UxPlay is not available on Intel builds — use the system AirPlay Receiver")
            return
        }
        guard !uxplayInstalling else { return }
        uxplayInstalling = true
        uxplayInstallMessage = L.t("正在下载 UxPlay…", "Downloading UxPlay…")
        AirPlayService.install(progress: { [weak self] msg in
            self?.uxplayInstallMessage = msg
        }) { [weak self] ok, err in
            guard let self = self else { return }
            self.uxplayInstalling = false
            self.uxplayAvailable = AirPlayService.isAvailable
            if ok {
                self.uxplayInstallMessage = nil
                Log.shared.info("UxPlay optional install: ready (available=\(self.uxplayAvailable))")
                if self.store.settings.airplayEnabled { self.startAirPlayIfNeeded() }
            } else {
                self.uxplayInstallMessage = L.t("安装失败：", "Install failed: ") + (err ?? "?")
                Log.shared.error("UxPlay optional install failed: \(err ?? "?")")
            }
        }
    }

    // MARK: - 消息（LocalSend 文字消息 / 网页「发消息到电脑」）

    private var messagesFile: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Yanque/Cast/messages.json")
    }

    private static func loadStoredMessages() -> [ReceivedMessage] {
        let f = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Yanque/Cast/messages.json")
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
        // [yanque] 收到的文件也放进搁架（与 T1 扫码网页传同一落点）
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
                        body: preview)
        MessageWindowController.shared.show()
    }

    func clearMessages() {
        messages.removeAll()
        saveMessages()
    }

    func refreshLocalSendDevices() {
        localSend?.refreshDevices()
    }

    /// 发送文件给选中的 LocalSend 设备（手机 LocalSend / 另一台幕投）。
    func sendFiles(_ urls: [URL], to device: LSDevice) {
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
                Notifier.notify(title: AppIdentity.name,
                                body: L.t("已发送 \(names.count) 个文件到 \(device.alias)",
                                          "Sent \(names.count) file(s) to \(device.alias)"))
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

    /// 手机浏览器上传页地址（示例 http://192.168.0.114:55680/files）。
    var webUploadURL: String {
        let host = addressText.components(separatedBy: " · ").first ?? addressText
        return "http://\(host)/files"
    }

    private func startLocalSendIfNeeded() {
        guard store.settings.localSendEnabled, localSend == nil else { return }
        let svc = LocalSendService(alias: settings.friendlyName, fingerprint: settings.uuid)
        svc.onFilesReceived = { count, bytes, from in
            let mb = String(format: "%.1f", Double(bytes) / 1_048_576.0)
            Notifier.notify(title: AppIdentity.name,
                            body: L.t("收到 \(count) 个文件（\(from)，\(mb) MB）→ 下载/幕投/",
                                      "Received \(count) file(s) from \(from), \(mb) MB → Downloads/幕投/"))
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

    func setAirPlay(_ on: Bool) {
        guard on != store.settings.airplayEnabled else { return }
        store.update { $0.airplayEnabled = on }
        settings = store.settings
        if on {
            startAirPlayIfNeeded()
        } else {
            airPlayService.stop()
            airplayRunning = false
            stopAirPlayWatch()
        }
    }

    /// NVA (哔哩必连) adds a NirvanaControl service to the device description → restart the server.
    func setNVA(_ on: Bool) {
        guard on != store.settings.nvaEnabled else { return }
        store.update { $0.nvaEnabled = on }
        settings = store.settings
        Log.shared.info("NVA → \(on)")
        if isRunning { stop(); start() }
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

    func setAutoCheckUpdate(_ on: Bool) {
        store.update { $0.autoCheckUpdate = on }
        settings = store.settings
    }

    /// Finder → the config directory (settings.json, live.m3u8, macast.ass, watch_later…).
    func openConfigDirectory() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Yanque/Cast", isDirectory: true)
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
        // [yanque] StatusBarController not migrated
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

    // MARK: - update check (About tab)

    func checkForUpdates() {
        guard !updateChecking else { return }
        updateChecking = true
        updateStatus = L.t("正在检查…", "Checking…")
        // github.com/…/releases/latest → 302 → …/releases/tag/vX.Y.Z: no API rate limit
        // (api.github.com is rate-limited on shared IPs, so it is only the fallback)
        let relURL = URL(string: "https://github.com/zlizpro/MacastNext/releases/latest")!
        var req = URLRequest(url: relURL)
        req.setValue("MacastNext", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 8
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, err in
            if err == nil, let final = resp?.url?.absoluteString,
               let r = final.range(of: "/releases/tag/") {
                let t = String(final[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                if !t.isEmpty {
                    DispatchQueue.main.async { self?.finishUpdateCheck(tag: t) }
                    return
                }
            }
            let url = URL(string: "https://api.github.com/repos/zlizpro/MacastNext/releases/latest")!
            var req2 = URLRequest(url: url)
            req2.setValue("MacastNext", forHTTPHeaderField: "User-Agent")
            req2.timeoutInterval = 8
            URLSession.shared.dataTask(with: req2) { [weak self] data, _, err2 in
                if let data = data,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let t = obj["tag_name"] as? String {
                    DispatchQueue.main.async { self?.finishUpdateCheck(tag: t) }
                } else {
                    let msg = L.t("暂无发布记录（或网络不可用）", "No releases found (or network unavailable)")
                    DispatchQueue.main.async {
                        self?.updateChecking = false
                        self?.updateStatus = msg
                        Log.shared.info("update check: \(msg) \(err2?.localizedDescription ?? "")")
                    }
                }
            }.resume()
        }.resume()
    }

    private static func versionTuple(_ s: String) -> [Int] {
        s.split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
    }

    private static func versionIsNewer(_ a: String, than b: String) -> Bool {
        let x = versionTuple(a), y = versionTuple(b)
        for i in 0..<max(x.count, y.count) {
            let xv = i < x.count ? x[i] : 0
            let yv = i < y.count ? y[i] : 0
            if xv != yv { return xv > yv }
        }
        return false
    }

    /// Called on the main queue with the latest release tag (e.g. "v0.8.1").
    private func finishUpdateCheck(tag: String) {
        let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let cur = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.8.1"
        // Semantic compare: only a strictly newer tag counts (a stale GitHub 302 cache may
        // still point at the previous release right after a publish).
        let hasNew = AppModel.versionIsNewer(latest, than: cur)
        let msg = hasNew ? L.t("发现新版本 \(latest)", "New version available: \(latest)")
            : L.t("已是最新版本", "Already up to date")
        if hasNew {
            Notifier.notify(title: AppIdentity.name, body: L.t("发现新版本 \(latest)（当前 \(cur)）", "New version \(latest) available (current \(cur))"))
        }
        updateChecking = false
        updateStatus = msg
        Log.shared.info("update check: \(msg)")
    }

    // MARK: - live playlist

    func reloadLive() {
        liveChannels = LivePlaylist.loadChannels()
        Log.shared.info("live channels loaded: \(liveChannels.count)")
    }

    func saveLivePlaylist(_ text: String) {
        try? text.write(to: LivePlaylist.fileURL, atomically: true, encoding: .utf8)
        reloadLive()
    }

    func playLive(_ ch: LiveChannel) {
        guard let core = core else { return }
        liveRetryTried.remove(ch.url)      // a fresh pick may retry once again if the stream hiccups
        Log.shared.info("live channel play: \(ch.title) \(ch.url)")
        Task { await core.playFromUI(url: ch.url, title: ch.title) }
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
              let ch = liveChannels.first(where: { $0.url == curURL }),
              !liveRetryTried.contains(ch.url) else { return }
        liveRetryTried.insert(ch.url)
        liveRetrying = true
        Log.shared.info("live stream error → retry once: \(ch.title)")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            liveRetrying = false
            await core.playFromUI(url: ch.url, title: ch.title)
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
