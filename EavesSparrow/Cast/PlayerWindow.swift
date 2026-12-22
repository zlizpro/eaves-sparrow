import AppKit
import SwiftUI
import Combine
import CLibMPV

// MARK: - HUD state shared between engine and SwiftUI

final class PlayerHUDModel: ObservableObject {
    @Published var title: String = ""
    @Published var subtitle: String = "来自 DLNA"
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var volume: Int = 100
    @Published var isPaused: Bool = false
    /// HUD (title tag + control bar) auto-hides after a few seconds of mouse inactivity.
    @Published var controlsVisible: Bool = true
    // photo slideshow (cast photos → local cache)
    @Published var photoMode: Bool = false
    @Published var photoIndex: Int = 0
    @Published var photoCount: Int = 0
    @Published var photoAuto: Bool = false

    var onPlayPause: (() -> Void)?
    var onStop: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onVolume: ((Int) -> Void)?
    var onFullscreen: (() -> Void)?
    var onClose: (() -> Void)?
    var onPrevPhoto: (() -> Void)?
    var onNextPhoto: (() -> Void)?
    var onTogglePhotoAuto: (() -> Void)?
}

// MARK: - HUD (top title tag + bottom control bar)

struct PlayerHUDView: View {
    @ObservedObject var hud: PlayerHUDModel

    var body: some View {
        VStack(spacing: 0) {
            // top tag: "标题 — 来自 DLNA" — floating text with a shadow, NO background band
            HStack(spacing: 6) {
                Text(hud.title.isEmpty ? L.t("正在播放", "Now playing") : hud.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("— \(hud.subtitle)")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.85), radius: 3, x: 0, y: 1)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .allowsHitTesting(false)

            Spacer(minLength: 0)

            // bottom control bar over a soft gradient scrim (fades to transparent, no hard edge)
            VStack(spacing: 6) {
                if hud.photoMode {
                    // cast-photo slideshow: prev / next / auto over the locally cached photos
                    HStack(spacing: 8) {
                        Button(L.t("◀ 上一张", "◀ Prev")) { hud.onPrevPhoto?() }
                        Button(L.t("下一张 ▶", "Next ▶")) { hud.onNextPhoto?() }
                        Button(hud.photoAuto ? L.t("⏸ 停止轮播", "⏸ Stop slideshow") : L.t("▶ 自动轮播", "▶ Slideshow")) { hud.onTogglePhotoAuto?() }
                        Spacer(minLength: 0)
                        Text(hud.photoCount > 0 ? "\(hud.photoIndex + 1) / \(hud.photoCount)" : "")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .foregroundStyle(.white)
                } else {
                    HStack(spacing: 8) {
                        Text(formatTime(hud.position))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white)
                            .frame(width: 58, alignment: .trailing)
                        Slider(value: Binding(
                            get: { hud.position },
                            set: { v in hud.position = v; hud.onSeek?(v) }
                        ), in: 0...max(hud.duration, 0.1))
                        .controlSize(.small)
                        Text(formatTime(hud.duration))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white)
                            .frame(width: 58, alignment: .leading)
                    }
                }
                HStack(spacing: 8) {
                    if !hud.photoMode {
                        Button(hud.isPaused ? L.t("▶ 播放", "▶ Play") : L.t("⏸ 暂停", "⏸ Pause")) { hud.onPlayPause?() }
                    }
                    Button(L.t("⏹ 停止", "⏹ Stop")) { hud.onStop?() }
                    Spacer(minLength: 0)
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(.white)
                    Slider(value: Binding(
                        get: { Double(hud.volume) },
                        set: { v in let iv = Int(v.rounded()); hud.volume = iv; hud.onVolume?(iv) }
                    ), in: 0...100)
                    .controlSize(.small)
                    .frame(width: 96)
                    Button(L.t("⛶ 全屏", "⛶ Fullscreen")) { hud.onFullscreen?() }
                    Button(L.t("✕ 关闭", "✕ Close")) { hud.onClose?() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 12)
            .padding(.top, 30)
            .padding(.bottom, 10)
            .background(
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.0), location: 0.0),
                        .init(color: .black.opacity(0.45), location: 0.42),
                        .init(color: .black.opacity(0.72), location: 1.0),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            )
        }
        .opacity(hud.controlsVisible ? 1 : 0)
        .animation(.easeInOut(duration: 0.2), value: hud.controlsVisible)
    }
}

// MARK: - Native photo view (cast photos are shown here, not through mpv)

/// Displays a decoded CGImage (aspect-fit, black background). Used for cast photos instead of
/// mpv: ImageIO decodes directly (EXIF orientation applied, HEIC supported, instant switch) and
/// the window can be resized to the image dimensions like original Macast's mpv does.
final class PhotoImageView: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(bounds)
        guard let img = image, img.width > 0, img.height > 0 else { return }
        let iw = CGFloat(img.width), ih = CGFloat(img.height)
        let bw = bounds.width, bh = bounds.height
        guard bw > 0, bh > 0 else { return }
        let scale = min(bw / iw, bh / ih)
        let dw = iw * scale, dh = ih * scale
        let rect = CGRect(x: (bw - dw) / 2, y: (bh - dh) / 2, width: dw, height: dh)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: rect)
    }
}

// MARK: - NSOpenGLView that mpv renders into

final class MPVOpenGLView: NSOpenGLView {
    weak var engine: LibMPVEngine?

    override init(frame frameRect: NSRect) {
        var attrs: [NSOpenGLPixelFormatAttribute] = [
            NSOpenGLPixelFormatAttribute(NSOpenGLPFAOpenGLProfile),
            NSOpenGLPixelFormatAttribute(NSOpenGLProfileVersion3_2Core),
            NSOpenGLPixelFormatAttribute(NSOpenGLPFAColorSize), 24,
            NSOpenGLPixelFormatAttribute(NSOpenGLPFAAlphaSize), 8,
            NSOpenGLPixelFormatAttribute(NSOpenGLPFADoubleBuffer),
            NSOpenGLPixelFormatAttribute(NSOpenGLPFAAccelerated),
            0,
        ]
        let pf = NSOpenGLPixelFormat(attributes: &attrs)!
        super.init(frame: frameRect, pixelFormat: pf)!
        wantsBestResolutionOpenGLSurface = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var isOpaque: Bool { true }

    override func prepareOpenGL() {
        super.prepareOpenGL()
        openGLContext?.makeCurrentContext()
        engine?.createRenderContext()
    }

    override func reshape() {
        super.reshape()
        openGLContext?.update()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let engine = engine, let rc = engine.renderCtx, let ctx = openGLContext else { return }
        ctx.makeCurrentContext()
        let scale = window?.backingScaleFactor ?? 1
        let w = max(1, Int32((bounds.width * scale).rounded()))
        let h = max(1, Int32((bounds.height * scale).rounded()))
        var fbo = mpv_opengl_fbo(fbo: 0, w: w, h: h, internal_format: 0)
        var flip: Int32 = 1
        var params: [mpv_render_param] = [
            mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_FBO, data: &fbo),
            mpv_render_param(type: MPV_RENDER_PARAM_FLIP_Y, data: &flip),
            mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
        ]
        MPVAPI.mpv_render_context_render(rc, &params)
        ctx.flushBuffer()
    }
}

// MARK: - Player window (GL view + SwiftUI HUD overlay)

final class PlayerWindowController: NSWindowController, NSWindowDelegate {
    let glView: MPVOpenGLView
    let photoView: PhotoImageView
    private let hud: PlayerHUDModel
    var onWindowWillClose: (() -> Void)?

    private var hideTimer: DispatchWorkItem?
    private var eventMonitor: Any?
    private var pausedSink: AnyCancellable?

    init(engine: LibMPVEngine, hud: PlayerHUDModel, ontop: Bool) {
        self.hud = hud
        let size = NSSize(width: 960, height: 540)
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: [.titled, .closable, .resizable, .miniaturizable],
                           backing: .buffered, defer: false)
        win.title = AppIdentity.name
        win.backgroundColor = .black
        win.isReleasedWhenClosed = false
        win.minSize = PlayerWindowController.minWindowSize
        win.level = ontop ? .floating : .normal
        win.collectionBehavior = [.fullScreenPrimary]

        glView = MPVOpenGLView(frame: NSRect(origin: .zero, size: size))
        glView.engine = engine
        glView.autoresizingMask = [.width, .height]

        photoView = PhotoImageView(frame: NSRect(origin: .zero, size: size))
        photoView.autoresizingMask = [.width, .height]
        photoView.isHidden = true

        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.addSubview(glView)
        container.addSubview(photoView)

        let hosting = NSHostingView(rootView: PlayerHUDView(hud: hud))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        container.addSubview(hosting)

        win.contentView = container

        super.init(window: win)
        win.delegate = self

        applyGeometry(size: SettingsStore.shared.settings.playerWindowSize,
                      position: SettingsStore.shared.settings.playerWindowPosition)

        hud.onFullscreen = { [weak self] in self?.window?.toggleFullScreen(nil) }
        hud.onClose = { [weak self] in self?.window?.close() }

        // HUD auto-hide: any mouse activity inside the window brings the HUD back.
        win.acceptsMouseMovedEvents = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .scrollWheel, .leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            if let self = self, let w = self.window, event.window === w {
                self.revealControls()
            }
            return event
        }
        pausedSink = hud.$isPaused.receive(on: RunLoop.main).sink { [weak self] paused in
            if paused { self?.revealControls() }
        }
    }

    /// Show title tag + control bar, then auto-hide after 3s of mouse inactivity (while playing).
    func revealControls() {
        hud.controlsVisible = true
        hideTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.hideTick() }
        hideTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    private func hideTick() {
        guard let win = window, win.isVisible else { return }
        if hud.isPaused { revealControls(); return }
        // keep the HUD up while the cursor is over the bottom control strip
        let p = win.convertPoint(fromScreen: NSEvent.mouseLocation)
        if p.y <= 110 && p.x >= 0 && p.x <= win.frame.width {
            hideTimer?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.hideTick() }
            hideTimer = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
            return
        }
        hud.controlsVisible = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    /// Position/size the window from the `playerWindowSize` (small|standard|large) and
    /// `playerWindowPosition` (center|topRight|topLeft|bottomRight|bottomLeft) settings.
    /// The window adapts to the content (photo/video pixel size), so the minimum is small.
    static let minWindowSize = NSSize(width: 160, height: 120)

    func applyGeometry(size: String, position: String) {
        guard let win = window else { return }
        win.minSize = PlayerWindowController.minWindowSize
        let screen = win.screen ?? NSScreen.main ?? NSScreen.screens.first
        if size == "fullscreen" {
            enterFullscreenIfNeeded()
            return
        }
        if win.styleMask.contains(.fullScreen) { win.toggleFullScreen(nil) }
        let content: NSSize
        switch size {
        case "small": content = NSSize(width: 640, height: 360)
        case "large": content = NSSize(width: 1280, height: 720)
        case "auto":
            // Macast: --autofit-larger=90% → fit the screen's usable area, 16:9
            let vf = (screen?.visibleFrame.size) ?? NSSize(width: 1440, height: 900)
            let w = min(vf.width * 0.9, vf.height * 0.9 * 16.0 / 9.0)
            content = NSSize(width: w.rounded(), height: (w * 9.0 / 16.0).rounded())
        default: content = NSSize(width: 960, height: 540)
        }
        let frameSize = win.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
        var origin = win.frame.origin
        if let vf = screen?.visibleFrame {
            let m: CGFloat = 24
            switch position {
            case "topRight": origin = CGPoint(x: vf.maxX - frameSize.width - m, y: vf.maxY - frameSize.height - m)
            case "topLeft": origin = CGPoint(x: vf.minX + m, y: vf.maxY - frameSize.height - m)
            case "bottomRight": origin = CGPoint(x: vf.maxX - frameSize.width - m, y: vf.minY + m)
            case "bottomLeft": origin = CGPoint(x: vf.minX + m, y: vf.minY + m)
            default: origin = CGPoint(x: vf.midX - frameSize.width / 2, y: vf.midY - frameSize.height / 2)
            }
        }
        win.setFrame(NSRect(origin: origin, size: frameSize), display: true)
    }

    /// `playerWindowSize == "fullscreen"` → open fullscreen (Macast's --fullscreen).
    func enterFullscreenIfNeeded() {
        guard let win = window else { return }
        guard SettingsStore.shared.settings.playerWindowSize == "fullscreen" else { return }
        guard !win.styleMask.contains(.fullScreen) else { return }
        DispatchQueue.main.async { win.toggleFullScreen(nil) }
    }

    func showWindow() {
        guard let win = window else { return }
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        revealControls()
        enterFullscreenIfNeeded()
    }

    func hideWindow() {
        hideTimer?.cancel()
        window?.orderOut(nil)
    }

    func shutdownWindow() {
        hideTimer?.cancel()
        if let m = eventMonitor {
            NSEvent.removeMonitor(m)
            eventMonitor = nil
        }
        window?.orderOut(nil)
        window?.delegate = nil
        close()
    }

    // MARK: - photo mode (native view instead of mpv)

    func showPhoto(_ image: CGImage) {
        photoView.image = image
        photoView.isHidden = false
        glView.isHidden = true
    }

    func hidePhoto() {
        photoView.isHidden = true
        photoView.image = nil
        glView.isHidden = false
        glView.needsDisplay = true
    }

    /// Both photos and videos adapt to their own pixel size AND to the 窗口大小 / 窗口位置
    /// settings — like original Macast (mpv --autofit + --geometry + auto-window-resize): the
    /// window fits the content inside the box given by playerWindowSize (small 640×360 ·
    /// standard 960×540 · large 1280×720 · auto 90% of the screen), never upscales past the
    /// content's own pixel size, and is placed according to playerWindowPosition.
    func fitWindowToImage(pixelSize: NSSize) { fitWindowToContent(pixelSize: pixelSize, kind: "photo") }
    func fitWindowToVideo(pixelSize: NSSize) { fitWindowToContent(pixelSize: pixelSize, kind: "video") }

    private func fitWindowToContent(pixelSize: NSSize, kind: String) {
        guard let win = window, !win.styleMask.contains(.fullScreen),
              pixelSize.width > 0, pixelSize.height > 0 else { return }
        let st = SettingsStore.shared.settings
        if st.playerWindowSize == "fullscreen" { return }   // fullscreen covers the screen anyway
        let screen = win.screen ?? NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let box: NSSize
        switch st.playerWindowSize {
        case "small": box = NSSize(width: 640, height: 360)
        case "large": box = NSSize(width: 1280, height: 720)
        case "auto": box = NSSize(width: vf.width * 0.9, height: vf.height * 0.9)
        default: box = NSSize(width: 960, height: 540)
        }
        // 自动（屏幕 90%）: fit — scale up or down to fill the 90% box keeping aspect.
        // small/standard/large: the box is a maximum; never upscale past the content's own size.
        let k: CGFloat = st.playerWindowSize == "auto"
            ? min(box.width / pixelSize.width, box.height / pixelSize.height)
            : min(1, box.width / pixelSize.width, box.height / pixelSize.height)
        let content = NSSize(width: max(1, (pixelSize.width * k).rounded()),
                             height: max(1, (pixelSize.height * k).rounded()))
        win.minSize = PlayerWindowController.minWindowSize
        let newFrameSize = win.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
        let m: CGFloat = 24
        var origin = CGPoint(x: vf.midX - newFrameSize.width / 2, y: vf.midY - newFrameSize.height / 2)
        switch st.playerWindowPosition {
        case "topRight": origin = CGPoint(x: vf.maxX - newFrameSize.width - m, y: vf.maxY - newFrameSize.height - m)
        case "topLeft": origin = CGPoint(x: vf.minX + m, y: vf.maxY - newFrameSize.height - m)
        case "bottomRight": origin = CGPoint(x: vf.maxX - newFrameSize.width - m, y: vf.minY + m)
        case "bottomLeft": origin = CGPoint(x: vf.minX + m, y: vf.minY + m)
        default: break
        }
        win.setFrame(NSRect(origin: origin, size: newFrameSize), display: true)
        Log.shared.info("\(kind) window fit → content \(Int(content.width))×\(Int(content.height)) (source \(Int(pixelSize.width))×\(Int(pixelSize.height)), size=\(st.playerWindowSize), pos=\(st.playerWindowPosition))")
    }

    func windowWillClose(_ notification: Notification) {
        onWindowWillClose?()
    }
}
