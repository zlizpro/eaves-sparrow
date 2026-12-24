import Foundation

/// DLNA/UPnP AVTransport + RenderingControl + ConnectionManager state machine.
/// Single actor-isolated state owner: SOAP actions and playback events both mutate it here.
actor DLNACore {
    private(set) var state = DLNAState()
    private var engine: PlaybackEngine?
    private var onChange: (@Sendable (Set<String>, [String: String]) -> Void)?
    private var onDisplay: (@Sendable (NowPlaying?) -> Void)?
    /// Called for every SetAVTransportURI: (uri, metadata, title). AppModel caches cast photos.
    private var onCastMedia: (@Sendable (String, String, String) -> Void)?
    private var pending: Set<String> = []
    /// True between "auto-advance started" and the next file's start-file event (suppresses idle→STOPPED).
    private var autoAdvancing = false
    /// True right after a local load (NVA / live channel switch) until the new file starts:
    /// mpv reports end-file(reason "stop") for the replaced file, which must not mark STOPPED.
    private var suppressStopEnded = false

    static let sinkProtocolInfo: String = [
        "http-get:*:video/mp4:*", "http-get:*:video/x-matroska:*", "http-get:*:video/webm:*",
        "http-get:*:video/x-flv:*", "http-get:*:video/mpeg:*", "http-get:*:video/MP2T:*",
        "http-get:*:application/vnd.apple.mpegurl:*", "http-get:*:application/x-mpegURL:*",
        "http-get:*:audio/mpeg:*", "http-get:*:audio/mp4:*", "http-get:*:audio/x-flac:*",
        "http-get:*:audio/wav:*", "http-get:*:audio/x-ms-wma:*",
        "http-get:*:image/jpeg:*", "http-get:*:image/png:*", "http-get:*:image/gif:*",
        "http-get:*:image/webp:*", "http-get:*:image/bmp:*", "http-get:*:*:*",
    ].joined(separator: ",")

    // MARK: - wiring

    func setHandlers(onChange: @escaping @Sendable (Set<String>, [String: String]) -> Void,
                     onDisplay: @escaping @Sendable (NowPlaying?) -> Void) {
        self.onChange = onChange
        self.onDisplay = onDisplay
    }

    func setCastMediaHandler(_ h: @escaping @Sendable (String, String, String) -> Void) {
        onCastMedia = h
    }

    func attach(engine: PlaybackEngine, defaultVolume: Int) {
        self.engine = engine
        state.volume = max(0, min(100, defaultVolume))
        engine.setVolume(state.volume)
        Log.shared.info("DLNACore attached engine, volume=\(state.volume)")
        notifyDisplay()
    }

    // MARK: - SOAP actions

    func handle(service: String, action: String, params: [String: String], peerIP: String? = nil) async -> Result<[(String, String)], SOAPError> {
        defer { flush() }
        switch (service, action) {

        // ---- AVTransport ----
        case ("AVTransport", "SetAVTransportURI"):
            let uri = params["CurrentURI"] ?? ""
            let meta = params["CurrentURIMetaData"] ?? ""
            if let p = peerIP, !p.isEmpty { state.peerIP = p }
            state.currentURI = uri
            state.currentURIMetaData = meta
            state.currentTrackURI = uri
            state.currentTrackMetaData = meta
            state.currentTrackTitle = extractTitle(from: meta) ?? AppIdentity.name
            state.relativeTimePosition = "00:00:00"
            state.absoluteTimePosition = "00:00:00"
            state.currentMediaDuration = "00:00:00"
            state.currentTrackDuration = "00:00:00"
            state.positionSeconds = 0
            state.durationSeconds = 0
            state.numberOfTracks = 1
            state.currentTrack = 1
            state.playbackStorageMedium = "NETWORK"
            state.nextURI = ""
            state.nextURIMetaData = ""
            state.transportStatus = "OK"
            // the replaced file's end-file(reason "stop") arrives right after the new loadfile —
            // don't let it flip the fresh item to STOPPED (images never send playbackRestart/eof)
            suppressStopEnded = true
            setTransport(.pausedPlayback)
            mark("CurrentMediaDuration", "CurrentTrackDuration", "CurrentTrack", "NumberOfTracks", "TransportStatus")
            Log.shared.info("SetAVTransportURI uri=\(uri) engineAttached=\(engine != nil)")
            onCastMedia?(uri, meta, state.currentTrackTitle)
            // Photos: don't let mpv fetch the remote URL too — the photo cache downloads the image
            // once (single pull from the phone's server) and AppModel plays the cached local file;
            // double-fetching the same ~4 MB JPEG made phone→receiver switches take seconds.
            if PhotoCache.isImageLike(uri: uri, meta: meta) && (uri.lowercased().hasPrefix("http://") || uri.lowercased().hasPrefix("https://")) {
                Log.shared.info("SetAVTransportURI(image): waiting for local cache → then play")
                return .success([])
            }
            engine?.load(url: uri, start: "0", title: state.currentTrackTitle)
            // Macast resumes playback right after SetAVTransportURI (renderer.set_media_resume());
            // phones that never send Play still start playing.
            engine?.play()
            return .success([])

        case ("AVTransport", "SetNextAVTransportURI"):
            state.nextURI = params["NextURI"] ?? ""
            state.nextURIMetaData = params["NextURIMetaData"] ?? ""
            return .success([])

        case ("AVTransport", "Play"):
            engine?.play()
            setTransport(.playing)
            return .success([])

        case ("AVTransport", "Pause"):
            engine?.pause()
            setTransport(.pausedPlayback)
            return .success([])

        case ("AVTransport", "Stop"):
            engine?.stopPlayback()
            setTransport(.stopped)
            return .success([])

        case ("AVTransport", "Seek"):
            let target = params["Target"] ?? "00:00:00"
            engine?.seek(to: target)
            if target.hasSuffix("%"), let ratio = parseTime(target) {
                let sec = ratio * state.durationSeconds
                state.positionSeconds = sec
                state.relativeTimePosition = formatTime(sec)
                state.absoluteTimePosition = formatTime(sec)
            } else if let sec = parseTime(target) {
                state.positionSeconds = sec
                state.relativeTimePosition = formatTime(sec)
                state.absoluteTimePosition = formatTime(sec)
            } else {
                state.relativeTimePosition = target
                state.absoluteTimePosition = target
            }
            return .success([])

        case ("AVTransport", "GetTransportInfo"):
            return .success([
                ("CurrentTransportState", state.transportState.rawValue),
                ("CurrentTransportStatus", state.transportStatus),
                ("CurrentSpeed", state.transportPlaySpeed),
            ])

        case ("AVTransport", "GetPositionInfo"):
            return .success([
                ("Track", String(state.currentTrack)),
                ("TrackDuration", state.currentTrackDuration),
                ("TrackMetaData", state.currentTrackMetaData),
                ("TrackURI", state.currentTrackURI),
                ("RelTime", state.relativeTimePosition),
                ("AbsTime", state.absoluteTimePosition),
                ("RelCount", String(state.relativeCounterPosition)),
                ("AbsCount", String(state.absoluteCounterPosition)),
            ])

        case ("AVTransport", "GetMediaInfo"):
            return .success([
                ("NrTracks", String(state.numberOfTracks)),
                ("MediaDuration", state.currentMediaDuration),
                ("CurrentURI", state.currentURI),
                ("CurrentURIMetaData", state.currentURIMetaData),
                ("NextURI", state.nextURI),
                ("NextURIMetaData", state.nextURIMetaData),
                ("PlayMedium", state.playbackStorageMedium),
                ("RecordMedium", "NOT_IMPLEMENTED"),
                ("WriteStatus", "NOT_IMPLEMENTED"),
            ])

        case ("AVTransport", "GetDeviceCapabilities"):
            return .success([
                ("PlayMedia", "NONE,NETWORK"),
                ("RecMedia", "NOT_IMPLEMENTED"),
                ("RecQualityModes", "NOT_IMPLEMENTED"),
            ])

        case ("AVTransport", "GetTransportSettings"):
            return .success([
                ("PlayMode", state.currentPlayMode),
                ("RecQualityMode", "NOT_IMPLEMENTED"),
            ])

        case ("AVTransport", "SetPlayMode"):
            state.currentPlayMode = params["NewPlayMode"] ?? state.currentPlayMode
            return .success([])

        case ("AVTransport", "GetCurrentTransportActions"):
            return .success([("Actions", state.currentTransportActions)])

        case ("AVTransport", "Next"):
            _ = startNextIfAny()
            return .success([])

        case ("AVTransport", "Previous"):
            if state.positionSeconds > 1, !state.currentURI.isEmpty {
                engine?.seek(to: "0")
                state.positionSeconds = 0
                state.relativeTimePosition = "00:00:00"
                state.absoluteTimePosition = "00:00:00"
            }
            return .success([])

        // ---- RenderingControl ----
        case ("RenderingControl", "GetVolume"):
            return .success([("CurrentVolume", String(state.volume))])

        case ("RenderingControl", "SetVolume"):
            let v = Int(params["DesiredVolume"] ?? "") ?? state.volume
            let clamped = max(0, min(100, v))
            state.volume = clamped
            mark("Volume")
            engine?.setVolume(clamped)
            return .success([])

        case ("RenderingControl", "GetVolumeDB"):
            // UPnP: VolumeDB = 256 * log10(Volume / 100)  (0 → 0 dB, 100 → 0 dB, 50 → -77 dB)
            let db: Int
            if state.volume <= 0 {
                db = -32767
            } else {
                db = Int((256.0 * log10(Double(state.volume) / 100.0)).rounded())
            }
            return .success([("CurrentVolume", String(db))])

        case ("RenderingControl", "GetVolumeDBRange"):
            return .success([("MinValue", "-32767"), ("MaxValue", "32767")])

        case ("RenderingControl", "GetMute"):
            return .success([("CurrentMute", state.mute ? "1" : "0")])

        case ("RenderingControl", "SetMute"):
            let b = parseBool(params["DesiredMute"] ?? "0")
            state.mute = b
            mark("Mute")
            engine?.setMute(b)
            return .success([])

        case ("RenderingControl", "ListPresets"):
            return .success([("CurrentPresetNameList", "FactoryDefaults")])

        case ("RenderingControl", "SelectPreset"):
            return .success([])

        // ---- ConnectionManager ----
        case ("ConnectionManager", "GetProtocolInfo"):
            return .success([("Source", ""), ("Sink", Self.sinkProtocolInfo)])

        case ("ConnectionManager", "GetCurrentConnectionIDs"):
            return .success([("ConnectionIDs", "0")])

        case ("ConnectionManager", "GetCurrentConnectionInfo"):
            return .success([
                ("RcsID", "0"), ("AVTransportID", "0"), ("ProtocolInfo", ""),
                ("PeerConnectionManager", ""), ("PeerConnectionID", "-1"),
                ("Direction", "Input"), ("Status", "OK"),
            ])

        case ("ConnectionManager", "PrepareForConnection"):
            return .success([("ConnectionID", "0"), ("AVTransportID", "0"), ("RcsID", "0")])

        case ("ConnectionManager", "ConnectionComplete"):
            return .success([])

        // ---- NirvanaControl (NVA / 哔哩必连) ----
        // These SOAP actions only need to answer with the SCPD default state values (like
        // Macast's generic action fallback); real control happens over the binary connection.
        case ("NirvanaControl", "GetAppInfo"):
            return .success([
                ("PackageName", "com.xiaodianshi.tv.yst"),
                ("AppKey", "0000000000000000"),
                ("Signature", "0000000000000000"),
                ("CurrentSignedIn", "1"),
            ])

        case ("NirvanaControl", "PrepareForMirrorProjection"):
            return .success([("ScreenWidth", "0"), ("ScreenHeight", "0"), ("PushUrl", "")])

        case ("NirvanaControl", "GetPlayInfo"):
            return .success([("Content", "")])

        case ("NirvanaControl", "GetAccountInfo"):
            return .success([("VipInfo", "0")])

        case ("NirvanaControl", _):
            return .success([])

        default:
            return .failure(.invalidAction)
        }
    }

    // MARK: - snapshot for engine hot-swap (settings reload keeps playing)

    struct PlaybackSnapshot: Sendable {
        var url: String
        var title: String
        var position: Double
        var transport: TransportState
        var volume: Int
    }

    func playbackSnapshot() -> PlaybackSnapshot {
        PlaybackSnapshot(url: state.currentURI, title: state.currentTrackTitle,
                         position: state.positionSeconds, transport: state.transportState,
                         volume: state.volume)
    }

    /// Called right before attaching a fresh engine after a settings reload.
    /// `resuming`: a new engine emits an initial idle event — arm the suppression flags so it
    /// does not flip the preserved PLAYING/PAUSED state to STOPPED before the reload load begins.
    func engineReloaded(resuming: Bool) {
        autoAdvancing = false
        suppressStopEnded = resuming
    }

    // MARK: - NVA (哔哩必连) support

    struct NVAStatus: Sendable {
        var position: Double
        var duration: Double
        var volume: Int
        var mute: Bool
        var transport: TransportState
        var speed: Double
        var subVisible: Bool
    }

    /// URI currently loaded in the player (used by the GuoDuo protocol to tell whether the
    /// playing item is still the one it handed over).
    func playbackURI() -> String { state.currentURI }

    /// Attach an external subtitle file (e.g. GuoDuo danmaku rendered as ASS) to the current playback.
    func setDanmakuSubtitle(_ path: String) {
        engine?.setSubtitleFile(path)
    }

    private var subVisible = true
    private var onTransportEvent: (@Sendable (String) -> Void)?
    private var onProgressEvent: (@Sendable (Double, Double) -> Void)?
    /// Called when the current media reaches its natural end (EOF) — GuoDuo uses it to
    /// auto-advance to the next episode.
    private var onMediaEOF: (@Sendable () -> Void)?

    func setMediaEOFHandler(_ h: (@Sendable () -> Void)?) {
        onMediaEOF = h
    }

    func setNVAHooks(onTransport: @escaping @Sendable (String) -> Void,
                     onProgress: @escaping @Sendable (Double, Double) -> Void) {
        onTransportEvent = onTransport
        onProgressEvent = onProgress
    }

    func nvaStatus() -> NVAStatus {
        NVAStatus(position: state.positionSeconds, duration: state.durationSeconds, volume: state.volume,
                  mute: state.mute, transport: state.transportState,
                  speed: Double(state.transportPlaySpeed) ?? 1, subVisible: subVisible)
    }

    /// NVA play: like playFromUI but with a start offset, speed and subtitle visibility.
    func nvaPlay(url: String, title: String, startSeconds: Double, speed: Double, subtitleVisible: Bool) {
        let meta = didlMeta(title: title, url: url)
        state.currentURI = url
        state.currentURIMetaData = meta
        state.currentTrackURI = url
        state.currentTrackMetaData = meta
        state.currentTrackTitle = title
        state.relativeTimePosition = formatTime(startSeconds)
        state.absoluteTimePosition = formatTime(startSeconds)
        state.currentMediaDuration = "00:00:00"
        state.currentTrackDuration = "00:00:00"
        state.positionSeconds = startSeconds
        state.durationSeconds = 0
        state.numberOfTracks = 1
        state.currentTrack = 1
        state.playbackStorageMedium = "NETWORK"
        state.transportStatus = "OK"
        state.transportPlaySpeed = String(format: "%g", speed)
        subVisible = subtitleVisible
        setTransport(.playing)
        mark("CurrentMediaDuration", "CurrentTrackDuration", "CurrentTrack", "NumberOfTracks", "TransportStatus")
        let startStr = startSeconds > 0 ? String(format: "%.3f", startSeconds) : "0"
        Log.shared.info("NVA play url=\(url.prefix(100)) title=\(title) start=\(startStr) speed=\(speed)")
        suppressStopEnded = true
        engine?.load(url: url, start: startStr, title: title)
        engine?.setSpeed(speed)
        engine?.setSubtitleVisibility(subtitleVisible)
        engine?.play()
        flush()
    }

    func nvaSetSpeed(_ sp: Double) {
        state.transportPlaySpeed = String(format: "%g", sp)
        engine?.setSpeed(sp)
    }

    func nvaSetSubtitleVisible(_ v: Bool) {
        subVisible = v
        Log.shared.info("NVA subtitle visible=\(v)")
        engine?.setSubtitleVisibility(v)
    }

    func nvaSetSubtitleFile(_ path: String) {
        Log.shared.info("NVA subtitle file=\(path)")
        engine?.setSubtitleFile(path)
    }

    func nvaShowText(_ text: String, durationMs: Int) {
        engine?.showText(text, durationMs: durationMs)
    }

    func nvaSetTitle(_ t: String) {
        guard !t.isEmpty, t != state.currentTrackTitle else { return }
        state.currentTrackTitle = t
        engine?.setTitle(t)
        flush()
    }

    func nvaSeek(seconds: Double) {
        engine?.seek(to: String(Int(seconds.rounded())))
        state.positionSeconds = seconds
        state.relativeTimePosition = formatTime(seconds)
        state.absoluteTimePosition = formatTime(seconds)
        flush()
    }

    // MARK: - next / previous

    /// Promote the item queued via SetNextAVTransportURI to current and start it (auto-advance on EOF / Next).
    private func startNextIfAny() -> Bool {
        let next = state.nextURI
        guard !next.isEmpty else { return false }
        let meta = state.nextURIMetaData
        state.nextURI = ""
        state.nextURIMetaData = ""
        state.currentURI = next
        state.currentURIMetaData = meta
        state.currentTrackURI = next
        state.currentTrackMetaData = meta
        state.currentTrackTitle = extractTitle(from: meta) ?? next
        state.relativeTimePosition = "00:00:00"
        state.absoluteTimePosition = "00:00:00"
        state.currentMediaDuration = "00:00:00"
        state.currentTrackDuration = "00:00:00"
        state.positionSeconds = 0
        state.durationSeconds = 0
        state.numberOfTracks = 1
        state.currentTrack = 1
        state.playbackStorageMedium = "NETWORK"
        state.transportStatus = "OK"
        setTransport(.playing)
        mark("CurrentMediaDuration", "CurrentTrackDuration", "CurrentTrack", "NumberOfTracks", "TransportStatus")
        Log.shared.info("auto-advance to next URI \(next)")
        autoAdvancing = true
        suppressStopEnded = true
        engine?.load(url: next, start: "0", title: state.currentTrackTitle)
        engine?.play()
        return true
    }

    // MARK: - local UI playback (live channels)

    /// Playback started from the menu bar (live channel picker): same state changes as
    /// SetAVTransportURI + Play, so phones / GENA subscribers see the current item.
    func playFromUI(url: String, title: String) {
        let meta = didlMeta(title: title, url: url)
        state.currentURI = url
        state.currentURIMetaData = meta
        state.currentTrackURI = url
        state.currentTrackMetaData = meta
        state.currentTrackTitle = title
        state.relativeTimePosition = "00:00:00"
        state.absoluteTimePosition = "00:00:00"
        state.currentMediaDuration = "00:00:00"
        state.currentTrackDuration = "00:00:00"
        state.positionSeconds = 0
        state.durationSeconds = 0
        state.numberOfTracks = 1
        state.currentTrack = 1
        state.playbackStorageMedium = "NETWORK"
        state.transportStatus = "OK"
        setTransport(.playing)
        mark("CurrentMediaDuration", "CurrentTrackDuration", "CurrentTrack", "NumberOfTracks", "TransportStatus")
        Log.shared.info("UI play url=\(url) title=\(title)")
        suppressStopEnded = true
        engine?.load(url: url, start: "0", title: title)
        engine?.play()
        flush()
    }

    /// Fallback when the photo-cache download failed: load the cast URL in the engine directly.
    func playRemoteAsIs() {
        guard !state.currentURI.isEmpty else { return }
        Log.shared.info("photo fallback: engine loads \(state.currentURI) directly")
        suppressStopEnded = true
        engine?.load(url: state.currentURI, start: "0", title: state.currentTrackTitle)
        engine?.play()
        flush()
    }

    /// Switch to a locally cached cast photo (slideshow 上一张 / 下一张 / 自动轮播).
    /// Same state reset as playFromUI, but logs distinctly.
    func playLocalPhoto(path: String, title: String) {
        Log.shared.info("local photo → \(title) (\(path))")
        playFromUI(url: path, title: title)
    }

    private func didlMeta(title: String, url: String) -> String {
        "<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\">"
            + "<item id=\"0\" parentID=\"-1\" restricted=\"1\"><dc:title>\(xmlEscape(title))</dc:title>"
            + "<upnp:class>object.item.videoItem</upnp:class>"
            + "<res protocolInfo=\"http-get:*:*:*\">\(xmlEscape(url))</res></item></DIDL-Lite>"
    }

    // MARK: - playback events from engine

    func ingest(_ event: PlaybackEvent) {
        switch event {
        case .timePos(let t):
            state.positionSeconds = t
            let s = formatTime(t)
            if s != state.relativeTimePosition {
                state.relativeTimePosition = s
                state.absoluteTimePosition = s
                if state.durationSeconds > 0 { onProgressEvent?(t, state.durationSeconds) }
            }

        case .duration(let d):
            state.durationSeconds = d
            let s = formatTime(d)
            if state.currentMediaDuration != s {
                state.currentMediaDuration = s
                state.currentTrackDuration = s
                mark("CurrentMediaDuration", "CurrentTrackDuration")
                if d > 0 { onProgressEvent?(state.positionSeconds, d) }
            }

        case .pauseChanged(let p):
            switch state.transportState {
            case .playing where p: setTransport(.pausedPlayback)
            case .pausedPlayback where !p: setTransport(.playing)
            default: break
            }

        case .muteChanged(let m):
            if state.mute != m {
                state.mute = m
                mark("Mute")
            }

        case .volumeChanged(let v):
            let iv = Int(v.rounded())
            if state.volume != iv {
                state.volume = iv
                mark("Volume")
            }

        case .trackCount(let c):
            let n = max(0, c)
            state.currentTrack = n > 0 ? 1 : 0
            state.numberOfTracks = n
            mark("CurrentTrack", "NumberOfTracks")

        case .speedChanged(let sp):
            state.transportPlaySpeed = sp == sp.rounded() ? String(Int(sp)) : String(sp)

        case .fileLoaded:
            autoAdvancing = false
            suppressStopEnded = false
            state.transportStatus = "OK"

        case .playbackRestart:
            autoAdvancing = false
            suppressStopEnded = false
            if state.transportState == .pausedPlayback { setTransport(.playing) }

        case .eof:
            if !startNextIfAny() {
                setTransport(.noMediaPresent)
                state.currentTrack = 0
                mark("CurrentTrack")
            }
            onMediaEOF?()

        case .ended(let reason):
            // "redirect" = mpv replaced the file for the next item (loadfile replace / auto-advance):
            // not a user stop, keep the transport state that the switch set.
            // "stop" right after a local load is the replaced file ending → also not a user stop.
            Log.shared.info("engine ended reason=\(reason) suppress=\(suppressStopEnded)")
            if reason != "redirect" && !(suppressStopEnded && reason == "stop") {
                autoAdvancing = false
                setTransport(.stopped)
            }

        case .idle:
            // After EOF mpv goes idle before the next item's loadfile takes effect — don't mark
            // STOPPED while an auto-advance / local (NVA) load is in flight.
            if !autoAdvancing, !suppressStopEnded,
               state.transportState == .playing || state.transportState == .pausedPlayback {
                setTransport(.stopped)
            }

        case .error:
            autoAdvancing = false
            suppressStopEnded = false
            state.transportStatus = "ERROR_OCCURRED"
            setTransport(.stopped)
            mark("TransportStatus")
        }
        flush()
    }

    // MARK: - GENA snapshot

    func snapshot(service: String) -> [String: String] {
        var d: [String: String] = [:]
        for n in DLNAObserved.byService[service] ?? [] { d[n] = observedValue(n) }
        return d
    }

    // MARK: - internals

    private func setTransport(_ s: TransportState) {
        if state.transportState != s {
            state.transportState = s
            mark("TransportState")
            onTransportEvent?(s.rawValue)
        }
    }

    private func mark(_ names: String...) {
        pending.formUnion(names)
    }

    private func flush() {
        if !pending.isEmpty {
            var values: [String: String] = [:]
            for n in pending { values[n] = observedValue(n) }
            let names = pending
            pending.removeAll()
            onChange?(names, values)
        }
        notifyDisplay()
    }

    private func observedValue(_ name: String) -> String {
        switch name {
        case "TransportState": return state.transportState.rawValue
        case "TransportStatus": return state.transportStatus
        case "CurrentMediaDuration": return state.currentMediaDuration
        case "CurrentTrackDuration": return state.currentTrackDuration
        case "CurrentTrack": return String(state.currentTrack)
        case "NumberOfTracks": return String(state.numberOfTracks)
        case "Volume": return String(state.volume)
        case "Mute": return state.mute ? "1" : "0"
        case "SinkProtocolInfo": return Self.sinkProtocolInfo
        case "CurrentConnectionIDs": return "0"
        case "A_ARG_TYPE_Direction": return "Input"
        default: return ""
        }
    }

    private func notifyDisplay() {
        let hasMedia = !state.currentURI.isEmpty || state.transportState != .noMediaPresent
        guard hasMedia else {
            onDisplay?(nil)
            return
        }
        let fromDLNA = L.t("来自 DLNA", "From DLNA")
        let src = state.peerIP.isEmpty ? fromDLNA : "\(fromDLNA) · \(state.peerIP)"
        let np = NowPlaying(
            title: state.currentTrackTitle.isEmpty ? "—" : state.currentTrackTitle,
            source: src,
            url: state.currentURI,
            transport: state.transportState,
            position: state.positionSeconds,
            duration: state.durationSeconds,
            volume: state.volume,
            mute: state.mute
        )
        onDisplay?(np)
    }

    private func extractTitle(from meta: String) -> String? {
        for tag in ["dc:title", "title"] {
            guard let r1 = meta.range(of: "<\(tag)>"),
                  let r2 = meta.range(of: "</\(tag)>", range: r1.upperBound..<meta.endIndex) else { continue }
            var t = String(meta[r1.upperBound..<r2.lowerBound])
            t = t.replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return nil
    }
}
