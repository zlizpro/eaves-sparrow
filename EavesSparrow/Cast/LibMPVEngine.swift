import Foundation
import AppKit
import CLibMPV

/// In-process libmpv engine: mpv_render_context (OpenGL) drawn into an NSOpenGLView inside
/// our own NSWindow, with a SwiftUI HUD overlay. Replaces the external mpv process (M4).
final class LibMPVEngine: NSObject, PlaybackEngine {
    var onEvent: ((PlaybackEvent) -> Void)?
    var onPhotoPrev: (() -> Void)?
    var onPhotoNext: (() -> Void)?
    var onPhotoToggleAuto: (() -> Void)?

    private let hwdecEnabled: Bool
    private let ontop: Bool
    private let forceDedicated: Bool

    private var mpv: OpaquePointer?
    private(set) var renderCtx: OpaquePointer?
    private var eventRunning = false
    private let eventQueue = DispatchQueue(label: "MacastNext.libmpv.events")
    private var pendingLoad: (url: String, start: String, fields: String?)?
    /// True while a cast photo is shown in the native photo view (mpv is idle).
    private var photoShowing = false
    // Lazy mpv instance + idle release (aligned with Macast Next 0.8.2): nothing runs until first load.
    private var idleTimer: DispatchSourceTimer?
    private var activePlayback = false
    private var idleShutdownDelay: TimeInterval {
        if let s = ProcessInfo.processInfo.environment["EAVESSPARROW_LIBMPV_IDLE_SECS"], let v = TimeInterval(s), v > 0 { return v }
        return 90
    }
    /// Displayed video size (mpv dwidth/dheight) — the window adapts to it like the photo view.
    private var videoW = 0
    private var videoH = 0
    private var lastVideoFitKey = ""

    private var windowController: PlayerWindowController?
    private let hud = PlayerHUDModel()
    private var pendingVolume: Int?
    private var pendingMute: Bool?

    init(ontop: Bool = true, hwdecEnabled: Bool = true, forceDedicated: Bool = false) {
        self.ontop = ontop
        self.hwdecEnabled = hwdecEnabled
        self.forceDedicated = forceDedicated
        super.init()
        hud.onPlayPause = { [weak self] in self?.hudTogglePlay() }
        hud.onStop = { [weak self] in self?.stopPlayback() }
        hud.onSeek = { [weak self] t in self?.seek(to: String(format: "%.2f", t)) }
        hud.onVolume = { [weak self] v in self?.setVolume(v) }
        hud.onPrevPhoto = { [weak self] in self?.onPhotoPrev?() }
        hud.onNextPhoto = { [weak self] in self?.onPhotoNext?() }
        hud.onTogglePhotoAuto = { [weak self] in self?.onPhotoToggleAuto?() }
        hud.subtitle = L.t("来自 DLNA", "From DLNA")
    }

    /// Photo-slideshow HUD state (set by AppModel; hops to the main queue).
    /// Audio-only cast: the app's AudioWindow is the UI, so keep the (blank) player window hidden.
    func suppressWindowForAudio() {
        guard !photoShowing else { return }
        DispatchQueue.main.async { [weak self] in self?.windowController?.hideWindow() }
    }

    func setPhotoHUD(mode: Bool, index: Int, count: Int, auto: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.hud.photoMode = mode
            self.hud.photoIndex = index
            self.hud.photoCount = count
            self.hud.photoAuto = auto
        }
    }

    /// Re-apply the window size/position settings (called when they change in Settings).
    func applyWindowPreferences() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let s = SettingsStore.shared.settings
            self.windowController?.applyGeometry(size: s.playerWindowSize, position: s.playerWindowPosition)
        }
    }

    // MARK: - lifecycle

    /// Lazy: the mpv instance (and its event thread) is created on the first load() and released
    /// again after `idleShutdownDelay` seconds of idling — no mpv cost while nothing is cast.
    func start() {
        Log.shared.info("libmpv engine ready (lazy: instance created on first load)")
    }

    private func createMPVIfNeeded() {
        guard mpv == nil else { return }
        guard MPVLoader.shared.load() else {
            let msg = L.t("内嵌播放器插件未安装（设置 → 投屏 → 播放器 → 下载）",
                          "Embedded player plugin is not installed (Settings → Cast → Player → Download)")
            Log.shared.error("libmpv: plugin not installed — " + msg)
            onEvent?(.error(msg))
            return
        }
        guard let h = MPVAPI.mpv_create() else {
            Log.shared.error("libmpv: mpv_create failed")
            onEvent?(.error("libmpv 初始化失败"))
            return
        }
        mpv = h
        let watchLaterDir = NSHomeDirectory() + "/Library/Application Support/EavesSparrow/Cast/watch_later"
        try? FileManager.default.createDirectory(atPath: watchLaterDir, withIntermediateDirectories: true)
        let opts: [(String, String)] = [
            ("vo", "libmpv"),
            ("hwdec", hwdecEnabled ? "auto" : "no"),
            ("macos-force-dedicated-gpu", forceDedicated ? "yes" : "no"),
            ("idle", "yes"),
            ("keep-open", "no"),
            ("image-display-duration", "inf"),
            // audio-only items: don't show a cover-art window from mpv — AudioWindow is the UI
            ("audio-display", "no"),
            ("save-position-on-quit", "yes"),
            ("watch-later-dir", watchLaterDir),
            ("terminal", "no"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            ("osc", "no"),
            ("osd-level", "0"),
            ("audio-display", "no"),
            ("force-window", "no"),
            ("load-scripts", "no"),
            ("ytdl", "no"),
        ]
        for (k, v) in opts { MPVAPI.mpv_set_option_string(h, k, v) }
        // user mpv Lua scripts (same idea as Macast's --script=<base>/scripts/*.lua).
        // `scripts` is a string-list option: set it as an MPV_FORMAT_NODE array (a plain
        // mpv_set_option_string replaces the list and a comma string isn't parsed here).
        let scripts = UserScripts.luaFiles()
        if !scripts.isEmpty {
            setOptionList(h, "scripts", scripts)
        }
        let rc = MPVAPI.mpv_initialize(h)
        guard rc >= 0 else {
            Log.shared.error("libmpv: mpv_initialize failed: \(String(cString: MPVAPI.mpv_error_string(rc)))")
            onEvent?(.error("libmpv 初始化失败"))
            mpv = nil
            return
        }
        let ver = MPVAPI.mpv_client_api_version()
        Log.shared.info("libmpv initialized (client api \(ver >> 16).\(ver & 0xFFFF))")

        if let v = pendingVolume { MPVAPI.mpv_set_property_string(h, "volume", String(v)) }
        if let m = pendingMute { MPVAPI.mpv_set_property_string(h, "mute", m ? "yes" : "no") }
        observeProperties()
        eventRunning = true
        eventQueue.async { [weak self] in self?.eventLoop() }
    }

    func shutdown() {
        // 强持有 self 直到 teardown 跑完：hot-swap 时调用方立刻放开引用，若弱引用可能还没轮到 teardown 就释放 → mpv 实例/窗口泄漏
        DispatchQueue.main.async { self.teardown() }
    }

    func shutdownSync() {
        if Thread.isMainThread {
            teardown()
        } else {
            DispatchQueue.main.sync { self.teardown() }
        }
    }

    private func teardown() {
        cancelIdleShutdown()
        activePlayback = false
        pendingLoad = nil
        videoW = 0
        videoH = 0
        lastVideoFitKey = ""
        eventRunning = false
        if let rc = renderCtx {
            // 先摘掉 update 回调，避免 free 期间/之后仍回调到已销毁的引擎
            MPVAPI.mpv_render_context_set_update_callback(rc, nil, nil)
            windowController?.glView.openGLContext?.makeCurrentContext()
            MPVAPI.mpv_render_context_free(rc)
            renderCtx = nil
        }
        if let h = mpv {
            MPVAPI.mpv_terminate_destroy(h)
            mpv = nil
        }
        // teardown (engine hot-swap) must not look like the user closing the window (→ Stop)
        windowController?.onWindowWillClose = nil
        windowController?.shutdownWindow()
        windowController = nil
        Log.shared.info("libmpv shutdown")
    }

    // MARK: - PlaybackEngine

    func load(url: String, start: String, title: String?) {
        let s = start.isEmpty ? "0" : start
        let parsed = URLHeaderParser.parse(url)
        let fallback = URL(string: parsed.url)?.lastPathComponent ?? "正在播放"
        let displayTitle = (title?.isEmpty == false) ? title! : fallback
        // Cast photos: native ImageIO photo view instead of mpv — instant switch, EXIF-correct,
        // HEIC-capable, and the window resizes to the image (original Macast behaviour).
        if PhotoCache.isImageLike(uri: parsed.url, meta: "") {
            loadPhoto(path: parsed.url, title: displayTitle, rawURL: url, start: s)
            return
        }
        if photoShowing {
            photoShowing = false
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.windowController?.hidePhoto()
                self.lastVideoFitKey = ""
                let st = SettingsStore.shared.settings
                self.windowController?.applyGeometry(size: st.playerWindowSize, position: st.playerWindowPosition)
            }
        }
        loadViaMPV(url: url, start: s, parsed: parsed, displayTitle: displayTitle)
    }

    private func loadViaMPV(url: String, start s: String, parsed: (url: String, httpHeaderFields: String?), displayTitle: String) {
        Log.shared.info("libmpv load requested \(url) start=\(s)")
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.cancelIdleShutdown()
            self.createMPVIfNeeded()
            guard self.mpv != nil else { return }
            self.ensureWindow()
            self.hud.title = displayTitle
            self.hud.position = 0
            self.hud.duration = 0
            self.lastVideoFitKey = ""      // let the new file's dwidth/dheight re-fit the window
            let item: (url: String, start: String, fields: String?) = (parsed.url, s, parsed.httpHeaderFields)
            if self.renderCtx != nil {
                self.applyLoad(item)
            } else {
                self.pendingLoad = item
            }
            self.windowController?.showWindow()
        }
    }

    // MARK: - native photo view (cast photos)

    private func loadPhoto(path: String, title: String, rawURL: String, start s: String) {
        Log.shared.info("photo view load \(path) title=\(title)")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (cg, px) = LibMPVEngine.decodePhoto(path: path)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.cancelIdleShutdown()
                guard let cg = cg else {
                    Log.shared.error("photo view: ImageIO could not decode \(path) → mpv fallback")
                    self.loadViaMPV(url: rawURL, start: s, parsed: URLHeaderParser.parse(rawURL), displayTitle: title)
                    return
                }
                self.cancelIdleShutdown()
                self.command(["stop"])          // stop any mpv playback (video → photo switch)
                self.photoShowing = true
                self.ensureWindow()
                self.hud.title = title
                self.hud.position = 0
                self.hud.duration = 0
                self.windowController?.showPhoto(cg)
                self.windowController?.fitWindowToImage(pixelSize: px)
                self.windowController?.showWindow()
            }
        }
    }

    /// ImageIO decode with EXIF orientation applied (thumbnail transform) and downsampling of
    /// very large photos to ≤4096 px. Returns the CGImage + its displayed pixel size.
    private static func decodePhoto(path: String) -> (CGImage?, NSSize) {
        let url = URL(fileURLWithPath: path)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return (nil, .zero) }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let pw = (props[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0
        let ph = (props[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0
        let orient = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        var size = NSSize(width: pw, height: ph)
        if [5, 6, 7, 8].contains(orient) { size = NSSize(width: ph, height: pw) }
        let maxPixel = Int(min(max(pw, ph), 4096))
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel > 0 ? maxPixel : 4096,
        ]
        let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
        return (cg, size)
    }

    func play() { setFlag("pause", false) }
    func pause() { setFlag("pause", true) }
    /// Flag properties via MPVAPI.mpv_set_property_string("yes"/"no") — `command(["set_property","pause","no"])`
    /// fails with invalid parameter in mpv 0.42 (string→flag conversion only works for some props).
    private func setFlag(_ name: String, _ value: Bool) {
        guard let h = mpv else { return }
        let rc = MPVAPI.mpv_set_property_string(h, name, value ? "yes" : "no")
        if rc < 0 {
            Log.shared.error("libmpv set property \(name) failed: \(String(cString: MPVAPI.mpv_error_string(rc)))")
        }
    }
    func stopPlayback() {
        if photoShowing {
            photoShowing = false
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.windowController?.hidePhoto()
                let st = SettingsStore.shared.settings
                self.windowController?.applyGeometry(size: st.playerWindowSize, position: st.playerWindowPosition)
                // Photos have no mpv playback → no MPV_EVENT_IDLE; hide the window explicitly
                // (a Stop from the phone / 断开投播 must close the photo window like external mpv).
                self.windowController?.hideWindow()
                if self.mpv != nil { self.scheduleIdleShutdown() }
            }
            return
        }
        command(["stop"])
    }
    func seek(to target: String) { command(["seek", target, "absolute"]) }

    func setVolume(_ v: Int) {
        let c = max(0, min(100, v))
        pendingVolume = c
        guard let h = mpv else { return }
        MPVAPI.mpv_set_property_string(h, "volume", String(c))
    }

    func setMute(_ m: Bool) {
        pendingMute = m
        guard let h = mpv else { return }
        MPVAPI.mpv_set_property_string(h, "mute", m ? "yes" : "no")
    }

    // MARK: - NVA extras (speed / danmaku subtitle / OSD text / title)

    func setSpeed(_ speed: Double) {
        guard let h = mpv else { return }
        MPVAPI.mpv_set_property_string(h, "speed", String(format: "%g", speed))
    }

    func setSubtitleFile(_ path: String) {
        command(["sub-add", path, "select"])
    }

    func setSubtitleVisibility(_ visible: Bool) {
        setFlag("sub-visibility", visible)
    }

    func showText(_ text: String, durationMs: Int) {
        command(["show-text", text, String(durationMs)])
    }

    func setTitle(_ title: String) {
        DispatchQueue.main.async { [weak self] in self?.hud.title = title }
    }

    // HUD helpers (called on main)
    private func hudTogglePlay() {
        guard let h = mpv else { return }
        let rc = MPVAPI.mpv_command_string(h, "cycle pause")
        if rc < 0 {
            Log.shared.error("libmpv cycle pause failed: \(String(cString: MPVAPI.mpv_error_string(rc)))")
        }
    }

    // MARK: - idle release (lazy mpv lifecycle)

    private func cancelIdleShutdown() {
        idleTimer?.cancel()
        idleTimer = nil
    }

    private func scheduleIdleShutdown() {
        cancelIdleShutdown()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + idleShutdownDelay)
        t.setEventHandler { [weak self] in self?.idleShutdownFired() }
        t.resume()
        idleTimer = t
    }

    private func idleShutdownFired() {
        idleTimer = nil
        guard mpv != nil, !activePlayback, !photoShowing else { return }
        Log.shared.info("libmpv idle \(Int(idleShutdownDelay))s → releasing instance")
        teardown()
    }

    // MARK: - window / render context

    private func ensureWindow() {
        guard windowController == nil else { return }
        let wc = PlayerWindowController(engine: self, hud: hud, ontop: ontop)
        wc.onWindowWillClose = { [weak self] in self?.stopPlayback() }
        windowController = wc
    }

    /// Called from MPVOpenGLView.prepareOpenGL() once the GL context is current.
    func createRenderContext() {
        guard renderCtx == nil, let h = mpv else { return }
        windowController?.glView.openGLContext?.makeCurrentContext()

        var initParams = mpv_opengl_init_params(
            get_proc_address: { _, name in
                guard let name = name else { return nil }
                return LibMPVEngine.glProc(String(cString: name))
            },
            get_proc_address_ctx: nil
        )
        let apiType = strdup(MPV_RENDER_API_TYPE_OPENGL)!
        defer { free(apiType) }
        var params: [mpv_render_param] = [
            mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(apiType)),
            mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, data: &initParams),
            mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
        ]
        var ctx: OpaquePointer?
        let rc = MPVAPI.mpv_render_context_create(&ctx, h, &params)
        guard rc >= 0, let ctx = ctx else {
            Log.shared.error("mpv_render_context_create failed: \(String(cString: MPVAPI.mpv_error_string(rc)))")
            return
        }
        renderCtx = ctx
        MPVAPI.mpv_render_context_set_update_callback(ctx, { cbCtx in
            guard let cbCtx = cbCtx else { return }
            let engine = Unmanaged<LibMPVEngine>.fromOpaque(cbCtx).takeUnretainedValue()
            DispatchQueue.main.async { [weak engine] in
                engine?.windowController?.glView.needsDisplay = true
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        Log.shared.info("libmpv render context ready")

        if let pl = pendingLoad {
            pendingLoad = nil
            applyLoad(pl)
        }
    }

    private static let glHandle: UnsafeMutableRawPointer? = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LAZY)

    static func glProc(_ name: String) -> UnsafeMutableRawPointer? {
        guard let h = glHandle else { return nil }
        return dlsym(h, name)
    }

    // MARK: - commands

    /// Set a string-list option before mpv_initialize (MPV_FORMAT_NODE with a node array).
    private func setOptionList(_ h: OpaquePointer, _ name: String, _ values: [String]) {
        let cstrs: [UnsafeMutablePointer<CChar>] = values.map { strdup($0)! }
        defer { cstrs.forEach { free($0) } }
        let nodes = UnsafeMutablePointer<mpv_node>.allocate(capacity: values.count)
        defer { nodes.deallocate() }
        for (i, c) in cstrs.enumerated() {
            nodes[i].format = MPV_FORMAT_STRING
            nodes[i].u.string = c
        }
        let list = UnsafeMutablePointer<mpv_node_list>.allocate(capacity: 1)
        defer { list.deallocate() }
        list.pointee.num = Int32(values.count)
        list.pointee.keys = nil
        list.pointee.values = nodes
        var node = mpv_node()
        node.format = MPV_FORMAT_NODE_ARRAY
        node.u.list = list
        let rc = MPVAPI.mpv_set_option(h, name, MPV_FORMAT_NODE, &node)
        if rc < 0 {
            Log.shared.error("libmpv set option \(name) failed: \(String(cString: MPVAPI.mpv_error_string(rc)))")
        } else {
            Log.shared.info("libmpv scripts: \(values.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))")
        }
    }

    private func applyLoad(_ item: (url: String, start: String, fields: String?)) {
        guard let h = mpv else { return }
        MPVAPI.mpv_set_property_string(h, "http-header-fields", item.fields ?? "")
        commandLoadfile(url: item.url, start: item.start)
    }

    private func command(_ args: [String]) {
        guard let h = mpv else { return }
        var c: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)!) }
        c.append(nil)
        let rc = MPVAPI.mpv_command(h, &c)
        for p in c {
            if let p = p { free(UnsafeMutablePointer(mutating: p)) }
        }
        if rc < 0 {
            Log.shared.error("libmpv command \(args.first ?? "?") failed: \(String(cString: MPVAPI.mpv_error_string(rc)))")
        }
    }

    /// loadfile <url> replace -1 {start: <start>} via mpv_command_node.
    private func commandLoadfile(url: String, start: String) {
        guard let h = mpv else { return }
        let strings = ["loadfile", url, "replace", "-1", "start", start]
        let cstrs: [UnsafeMutablePointer<CChar>] = strings.map { strdup($0)! }
        defer { cstrs.forEach { free($0) } }

        // options map {"start": start}
        let optKeys = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: 1)
        optKeys[0] = cstrs[4]
        let optValues = UnsafeMutablePointer<mpv_node>.allocate(capacity: 1)
        optValues[0].format = MPV_FORMAT_STRING
        optValues[0].u.string = cstrs[5]
        let optList = UnsafeMutablePointer<mpv_node_list>.allocate(capacity: 1)
        optList.pointee.num = 1
        optList.pointee.keys = optKeys
        optList.pointee.values = optValues
        defer { optKeys.deallocate(); optValues.deallocate(); optList.deallocate() }

        // positional args array
        let args = UnsafeMutablePointer<mpv_node>.allocate(capacity: 5)
        defer { args.deallocate() }
        for i in 0..<4 {
            args[i].format = MPV_FORMAT_STRING
            args[i].u.string = cstrs[i]
        }
        args[4].format = MPV_FORMAT_NODE_MAP
        args[4].u.list = optList

        let list = UnsafeMutablePointer<mpv_node_list>.allocate(capacity: 1)
        defer { list.deallocate() }
        list.pointee.num = 5
        list.pointee.keys = nil
        list.pointee.values = args

        var root = mpv_node()
        root.format = MPV_FORMAT_NODE_ARRAY
        root.u.list = list
        var result = mpv_node()
        let rc = MPVAPI.mpv_command_node(h, &root, &result)
        if rc < 0 {
            Log.shared.error("libmpv loadfile failed: \(String(cString: MPVAPI.mpv_error_string(rc)))")
        } else {
            MPVAPI.mpv_free_node_contents(&result)
        }
        Log.shared.info("libmpv loadfile sent \(url) start=\(start)")
    }

    private func observeProperties() {
        guard let h = mpv else { return }
        let props: [(UInt64, String, mpv_format)] = [
            (1, "volume", MPV_FORMAT_DOUBLE),
            (2, "time-pos", MPV_FORMAT_DOUBLE),
            (3, "pause", MPV_FORMAT_FLAG),
            (4, "mute", MPV_FORMAT_FLAG),
            (5, "duration", MPV_FORMAT_DOUBLE),
            (6, "track-list", MPV_FORMAT_NODE),
            (7, "speed", MPV_FORMAT_DOUBLE),
            (8, "dwidth", MPV_FORMAT_INT64),
            (9, "dheight", MPV_FORMAT_INT64),
        ]
        for (id, name, fmt) in props {
            let rc = MPVAPI.mpv_observe_property(h, id, name, fmt)
            if rc < 0 { Log.shared.error("libmpv observe \(name) failed: \(String(cString: MPVAPI.mpv_error_string(rc)))") }
        }
    }

    // MARK: - event loop (background thread)

    private func eventLoop() {
        guard let h = mpv else { return }
        while eventRunning {
            guard let evPtr = MPVAPI.mpv_wait_event(h, 0.25) else { break }
            let ev = evPtr.pointee
            switch ev.event_id {
            case MPV_EVENT_SHUTDOWN:
                return
            case MPV_EVENT_PROPERTY_CHANGE:
                handlePropertyChange(id: Int(ev.reply_userdata), data: ev.data)
            case MPV_EVENT_END_FILE:
                guard let raw = ev.data else { break }
                let ef = raw.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                switch ef.reason {
                case MPV_END_FILE_REASON_EOF:
                    onEvent?(.eof)
                case MPV_END_FILE_REASON_ERROR:
                    onEvent?(.error(String(cString: MPVAPI.mpv_error_string(ef.error))))
                case MPV_END_FILE_REASON_REDIRECT:
                    onEvent?(.ended(reason: "redirect"))
                default:
                    onEvent?(.ended(reason: "stop"))
                }
            case MPV_EVENT_START_FILE:
                onEvent?(.fileLoaded)
                DispatchQueue.main.async { [weak self] in
                    self?.activePlayback = true
                    self?.cancelIdleShutdown()
                }
            case MPV_EVENT_PLAYBACK_RESTART:
                onEvent?(.playbackRestart)
            case MPV_EVENT_IDLE:
                onEvent?(.idle)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.hud.position = 0
                    self.windowController?.hideWindow()
                    if self.activePlayback { self.activePlayback = false }
                    if self.mpv != nil && !self.photoShowing { self.scheduleIdleShutdown() }
                }
            default:
                break
            }
        }
    }

    private func handlePropertyChange(id: Int, data: UnsafeMutableRawPointer?) {
        guard let raw = data else { return }
        let p = raw.assumingMemoryBound(to: mpv_event_property.self).pointee
        guard p.format != MPV_FORMAT_NONE else { return }
        switch (id, p.format) {
        case (1, MPV_FORMAT_DOUBLE):
            if let d = p.data?.assumingMemoryBound(to: Double.self).pointee {
                onEvent?(.volumeChanged(d))
                DispatchQueue.main.async { [weak self] in self?.hud.volume = Int(d.rounded()) }
            }
        case (2, MPV_FORMAT_DOUBLE):
            if let d = p.data?.assumingMemoryBound(to: Double.self).pointee {
                onEvent?(.timePos(d))
                DispatchQueue.main.async { [weak self] in self?.hud.position = d }
            }
        case (3, MPV_FORMAT_FLAG):
            if let i = p.data?.assumingMemoryBound(to: Int32.self).pointee {
                let paused = i != 0
                onEvent?(.pauseChanged(paused))
                DispatchQueue.main.async { [weak self] in self?.hud.isPaused = paused }
            }
        case (4, MPV_FORMAT_FLAG):
            if let i = p.data?.assumingMemoryBound(to: Int32.self).pointee {
                onEvent?(.muteChanged(i != 0))
            }
        case (5, MPV_FORMAT_DOUBLE):
            if let d = p.data?.assumingMemoryBound(to: Double.self).pointee {
                onEvent?(.duration(d))
                DispatchQueue.main.async { [weak self] in self?.hud.duration = d }
            }
        case (6, MPV_FORMAT_NODE):
            let node = p.data!.assumingMemoryBound(to: mpv_node.self).pointee
            if node.format == MPV_FORMAT_NODE_ARRAY, let list = node.u.list {
                onEvent?(.trackCount(Int(list.pointee.num)))
            }
        case (7, MPV_FORMAT_DOUBLE):
            if let d = p.data?.assumingMemoryBound(to: Double.self).pointee {
                onEvent?(.speedChanged(d))
            }
        case (8, MPV_FORMAT_INT64):
            if let v = p.data?.assumingMemoryBound(to: Int64.self).pointee { videoW = Int(v); videoSizeChanged() }
        case (9, MPV_FORMAT_INT64):
            if let v = p.data?.assumingMemoryBound(to: Int64.self).pointee { videoH = Int(v); videoSizeChanged() }
        default:
            break
        }
    }

    /// mpv reports dwidth/dheight when a new video gets decoded: resize the window to the video
    /// (bounded by the 窗口大小 setting, placed per 窗口位置) — the video counterpart of photo fit.
    private func videoSizeChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.photoShowing, self.videoW > 0, self.videoH > 0 else { return }
            let key = "\(self.videoW)x\(self.videoH)"
            guard key != self.lastVideoFitKey else { return }
            self.lastVideoFitKey = key
            Log.shared.info("video size \(key) → fit window")
            self.windowController?.fitWindowToVideo(pixelSize: NSSize(width: self.videoW, height: self.videoH))
        }
    }
}
