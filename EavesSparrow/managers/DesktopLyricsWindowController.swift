//
//  DesktopLyricsWindowController.swift
//  eavesparrow
//
//  桌面逐行歌词窗（复刻 LyricsX 的 Karaoke 歌词窗）：
//  悬浮透明圆角条 — 当前行逐字/整行进度染色 + 下一行；
//  可拖拽并记住位置、鼠标划过隐藏、截屏隐藏。
//

import AppKit
import Combine
import Defaults
import Foundation
import LyricsCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class DesktopLyricsWindowController: NSObject {
    static let shared = DesktopLyricsWindowController()

    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var followCancellable: AnyCancellable?
    private var castCancellable: AnyCancellable?
    /// 投屏 / 电视直播播放中：桌面逐行歌词不与媒体同步出现（暂停显示，结束后恢复）
    private var castActive = false

    private override init() {
        super.init()
    }

    /// App 启动时调用：监听开关/设置并同步窗口
    func start() {
        Defaults.publisher(.lyricsDesktopEnabled).sink { [weak self] change in
            Task { @MainActor in self?.syncVisibility(enabled: change.newValue) }
        }.store(in: &cancellables)

        Defaults.publisher(.lyricsDesktopHideInScreenShot).sink { [weak self] change in
            Task { @MainActor in self?.applySharingType(hide: change.newValue) }
        }.store(in: &cancellables)

        Defaults.publisher(.lyricsDesktopClickThrough).sink { [weak self] change in
            Task { @MainActor in self?.window?.ignoresMouseEvents = change.newValue }
        }.store(in: &cancellables)

        Defaults.publisher(.lyricsFollowPlayer).sink { [weak self] change in
            Task { @MainActor in self?.updateFollowPlayer(enabled: change.newValue) }
        }.store(in: &cancellables)
        updateFollowPlayer(enabled: Defaults[.lyricsFollowPlayer])

        // 投屏 / 直播播放时（AppModel.nowPlaying 非空）强制隐藏歌词窗
        castCancellable = AppModel.shared.$nowPlaying
            .receive(on: DispatchQueue.main)
            .sink { [weak self] np in
                let active = np != nil
                guard let self else { return }
                Task { @MainActor in
                    guard self.castActive != active else { return }
                    self.castActive = active
                    self.syncVisibility(enabled: Defaults[.lyricsDesktopEnabled])
                }
            }

        syncVisibility(enabled: Defaults[.lyricsDesktopEnabled])
    }

    private func syncVisibility(enabled: Bool) {
        if enabled && !castActive {
            let w = ensureWindow()
            if !w.isVisible { w.orderFrontRegardless() }
            #if DEBUG
            print("[desktop] window=\(w.frame) content=\(w.contentView?.bounds ?? .zero) subviews=\(w.contentView?.subviews.count ?? -1) alpha=\(w.alphaValue)")
            #endif
        } else {
            window?.orderOut(nil)
        }
    }

    private func applySharingType(hide: Bool) {
        window?.sharingType = hide ? .none : .readOnly
    }

    /// 跟随播放器：有播放 → 自动开桌面歌词；停播 / 播放器退出（isPlayerIdle）→ 自动关
    private func updateFollowPlayer(enabled: Bool) {
        followCancellable = nil
        guard enabled else { return }
        followCancellable = MusicManager.shared.$isPlayerIdle
            .receive(on: DispatchQueue.main)
            .sink { idle in
                if idle {
                    if Defaults[.lyricsDesktopEnabled] { Defaults[.lyricsDesktopEnabled] = false }
                } else if !Defaults[.lyricsDesktopEnabled] {
                    Defaults[.lyricsDesktopEnabled] = true
                }
            }
    }

    private func ensureWindow() -> NSWindow {
        if let w = window { return w }
        let hosting = NSHostingView(rootView: DesktopLyricsHostView())
        hosting.frame = NSRect(x: 0, y: 0, width: 600, height: 150)
        let w = NSWindow(
            contentRect: hosting.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        w.contentView = hosting
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = .floating
        // .fullScreenAuxiliary: 全屏 App 的空间里也能显示（LyricsX 同样处理）
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        w.hidesOnDeactivate = false
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.acceptsMouseMovedEvents = true
        applySharingType(hide: Defaults[.lyricsDesktopHideInScreenShot])
        w.ignoresMouseEvents = Defaults[.lyricsDesktopClickThrough]
        window = w
        placeWindow(w)

        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidMove(_:)),
            name: NSWindow.didMoveNotification, object: w)
        return w
    }

    private func placeWindow(_ w: NSWindow) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let fx = Defaults[.lyricsDesktopXFactor]
        let fy = Defaults[.lyricsDesktopYFactor]
        let center = CGPoint(x: vf.minX + vf.width * fx, y: vf.minY + vf.height * fy)
        let size = w.frame.size
        w.setFrameOrigin(CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
    }

    @objc private func windowDidMove(_ note: Notification) {
        guard let w = note.object as? NSWindow, w === window,
              let screen = w.screen ?? NSScreen.main else { return }
        let vf = screen.visibleFrame
        let c = CGPoint(x: w.frame.midX, y: w.frame.midY)
        Defaults[.lyricsDesktopXFactor] = Double(min(max((c.x - vf.minX) / vf.width, 0), 1))
        Defaults[.lyricsDesktopYFactor] = Double(min(max((c.y - vf.minY) / vf.height, 0), 1))
    }

    /// 重置到默认位置（屏幕下方居中）
    func resetPosition() {
        Defaults[.lyricsDesktopXFactor] = 0.5
        Defaults[.lyricsDesktopYFactor] = 0.16
        if let w = window { placeWindow(w) }
    }
}

// MARK: - SwiftUI 内容

private struct DesktopLyricsHostView: View {
    @ObservedObject private var musicManager = MusicManager.shared
    @ObservedObject private var lyricsManager = LyricsManager.shared
    @Default(.lyricsDesktopFontSize) private var fontSize: Double
    @Default(.lyricsDesktopShowNext) private var showNext: Bool
    @Default(.lyricsDesktopMouseHide) private var mouseHide: Bool
    // [eavesparrow] 歌词三项增强
    @Default(.lyricsOffsetMs) private var offsetMs: Int
    @Default(.lyricsDesktopShowTranslation) private var showTranslation: Bool
    @Default(.lyricsDesktopFontDesign) private var fontDesign: String
    @Default(.lyricsDesktopColorHex) private var colorHex: String
    @Default(.lyricsDesktopOutline) private var outline: Bool
    @Default(.lyricsDesktopOpacity) private var opacity: Double
    @Default(.lyricsDesktopBackground) private var showBackground
    @Default(.lyricsDesktopHideOnPause) private var hideOnPause
    @Default(.lyricsDesktopClickThrough) private var clickThrough
    @Default(.lyricsDesktopSingleLine) private var singleLine
    @Default(.lyricsDesktopVertical) private var vertical
    @Default(.lyricsDesktopFurigana) private var furiganaEnabled
    @Default(.lyricsDesktopProgressColorHex) private var progressColorHex
    @Default(.lyricsDesktopShadowColorHex) private var shadowColorHex
    @Default(.lyricsDesktopGlow) private var glowEnabled
    @State private var hovering = false
    #if DEBUG
    private static var dbgLast: TimeInterval = 0

    private static func dbgLog(idx: Int, count: Int, elapsed: Double, line: LyricsLine, next: LyricsLine?) -> Void {
        let now = Date().timeIntervalSince1970
        guard now - dbgLast > 1.0 else { return }
        dbgLast = now
        let mm = MusicManager.shared
        NSLog("[lyrics-dbg] idx=%d/%d elapsed=%.2f pos=%.2f isPlaying=%d eT=%.2f rate=%.2f dur=%.1f progress=%.2f timetag=%d text=%@",
              idx, count, elapsed, line.position, mm.isPlaying ? 1 : 0, mm.elapsedTime, mm.playbackRate, mm.songDuration,
              LyricsDisplay.progress(line, elapsed: elapsed, next: next, songDuration: mm.songDuration),
              line.attachments.timetag != nil ? 1 : 0, line.content)
    }
    #endif

    private var size: CGFloat { CGFloat(fontSize) }

    /// 有歌词在显示、加载中或正在播放时才画胶囊；否则透明（不显示空黑条）
    private var hasContent: Bool {
        if let lines = lyricsManager.lyrics?.lines, !lines.isEmpty { return true }
        return lyricsManager.isLoading || musicManager.isPlaying
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !hasContent)) { timeline in
            Group {
                if hasContent {
                    content(elapsed: elapsedTime(at: timeline.date) + Double(offsetMs) / 1000.0)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                        .background {
                            if showBackground {
                                RoundedRectangle(cornerRadius: max(12, size / 2), style: .continuous)
                                    .fill(Color.black.opacity(0.62))
                            }
                        }
                } else {
                    Color.clear
                }
            }
            .frame(width: 600, height: 150, alignment: .center)
        }
        .opacity(opacity)
        .opacity(mouseHide && hovering ? 0 : 1)
        .opacity(hideOnPause && !musicManager.isPlaying ? 0 : 1)
        .animation(.easeInOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .onChange(of: furiganaEnabled) { _, on in
            if on { LyricsManager.shared.ensureFurigana() }
        }
        .contextMenu {
            let hasLyrics = lyricsManager.lyrics != nil
            Button("保存歌词为 .lrc…") { LyricsExporter.actionSaveAs() }
                .disabled(!hasLyrics)
            Button("保存到本地歌词文件夹") { LyricsExporter.actionSaveToLocalFolder() }
                .disabled(!hasLyrics || Defaults[.lyricsLocalFolderBookmark].isEmpty)
            Divider()
            Button("写入音乐文件（当前曲目）") { LyricsExporter.actionEmbedIntoMusicFile() }
                .disabled(!hasLyrics)
            Divider()
            Button("歌词列表…") { LyricsListWindowController.shared.show() }
            Button("标记为错误的歌词") { lyricsManager.markCurrentWrong() }
                .disabled(!hasLyrics)
            Button(clickThrough ? "解锁桌面歌词（取消点击穿透）" : "锁定桌面歌词（点击穿透）") {
                Defaults[.lyricsDesktopClickThrough].toggle()
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in _ = LyricsManager.shared.importLRC(from: url) }
            }
            return true
        }
    }

    @ViewBuilder
    private func content(elapsed: Double) -> some View {
        let lines = lyricsManager.lyrics.map { LyricsDisplay.filteredLines($0) } ?? []
        if !lines.isEmpty {
            let idx = currentIndex(lines, elapsed: elapsed)
            let line = lines[idx]
            // 真实下一行：用于算当前行进度/时长（不能被单行/竖排模式置 nil，否则进度会变成按整首歌时长算）
            let nextLine: LyricsLine? = idx + 1 < lines.count ? lines[idx + 1] : nil
            let next: LyricsLine? = (singleLine || vertical) ? nil : nextLine
            #if DEBUG
            let _ = Self.dbgLog(idx: idx, count: lines.count, elapsed: elapsed, line: line, next: nextLine)
            #endif
            VStack(spacing: size / 3.2) {
                if vertical {
                    verticalLine(line, elapsed: elapsed, next: nextLine)
                } else {
                    if furiganaEnabled, let f = LyricsDisplay.furiganaText(for: line) {
                        outlined(Text(LyricsDisplay.convert(f))
                            .font(font(size * 0.42))
                            .foregroundStyle(mainColor.opacity(0.7))
                            .lineLimit(1))
                    }
                    karaokeLine(line, elapsed: elapsed, next: nextLine)
                }
                if !singleLine, !vertical, showTranslation, let tr = line.attachments.translation(),
                   !tr.trimmingCharacters(in: .whitespaces).isEmpty {
                    outlined(Text(LyricsDisplay.convert(tr))
                        .font(font(size * 0.55))
                        .foregroundStyle(mainColor.opacity(0.78))
                        .lineLimit(1))
                }
                if !singleLine, !vertical, showNext, let next, !next.content.trimmingCharacters(in: .whitespaces).isEmpty {
                    outlined(Text(LyricsDisplay.convert(next.content))
                        .font(font(size * 0.62))
                        .foregroundStyle(mainColor.opacity(0.55))
                        .lineLimit(1))
                }
            }
        } else {
            Text(lyricsManager.isLoading ? "…" : (musicManager.isPlaying ? "♪" : ""))
                .font(.system(size: size * 0.8))
                .foregroundStyle(.white.opacity(0.6))
        }
    }

    @ViewBuilder
    private func karaokeLine(_ line: LyricsLine, elapsed: Double, next: LyricsLine?) -> some View {
        let progress = lineProgress(line, elapsed: elapsed, next: next)
        let text = LyricsDisplay.convert(line.content)
        ZStack(alignment: .leading) {
            // 整行发光（不随进度裁）
            if glowEnabled {
                Text(text)
                    .foregroundStyle(progressColor.opacity(0.75))
                    .blur(radius: max(4, size * 0.32))
            }
            outlined(Text(text).foregroundStyle(mainColor.opacity(0.4)))
            // 已唱部分：原版同步进度填充（进度色）
            outlined(Text(text).foregroundStyle(progressColor))
                .mask(alignment: .leading) {
                    GeometryReader { g in
                        Rectangle()
                            .frame(width: max(0, g.size.width * progress), height: g.size.height, alignment: .leading)
                    }
                }
        }
        .font(font(size, bold: true))
        .lineLimit(1)
    }

    /// 竖排模式：一字一行自上而下，同步进度按高度填充
    @ViewBuilder
    private func verticalLine(_ line: LyricsLine, elapsed: Double, next: LyricsLine?) -> some View {
        let chars = Array(LyricsDisplay.convert(line.content))
        let col = chars.map(String.init).joined(separator: "\n")
        let progress = lineProgress(line, elapsed: elapsed, next: next)
        let vsize = max(10, min(size, 132 / CGFloat(max(chars.count, 1))))
        ZStack(alignment: .top) {
            if glowEnabled {
                Text(col)
                    .foregroundStyle(progressColor.opacity(0.75))
                    .blur(radius: max(4, vsize * 0.32))
            }
            outlined(Text(col).foregroundStyle(mainColor.opacity(0.4)))
            outlined(Text(col).foregroundStyle(progressColor))
                .mask(alignment: .top) {
                    GeometryReader { g in
                        Rectangle()
                            .frame(width: g.size.width, height: max(0, g.size.height * progress), alignment: .top)
                    }
                }
        }
        .font(font(vsize, bold: true))
        .multilineTextAlignment(.center)
        .lineLimit(chars.count)
        .fixedSize()
    }

    // MARK: - 外观（[eavesparrow] 字体族 / 颜色 / 描边）

    private func font(_ s: CGFloat, bold: Bool = false) -> Font {
        let w: Font.Weight = bold ? .bold : .medium
        switch fontDesign {
        case "rounded": return .system(size: s, weight: w, design: .rounded)
        case "serif": return .system(size: s, weight: w, design: .serif)
        case "monospaced": return .system(size: s, weight: w, design: .monospaced)
        case "kaiti": return .custom("Kaiti SC", size: s).weight(w)
        default: return .system(size: s, weight: w)
        }
    }

    private var mainColor: Color { Color(hexString: colorHex) ?? .white }

    @ViewBuilder
    private func outlined<V: View>(_ view: V) -> some View {
        if outline {
            let sc = Color(hexString: shadowColorHex) ?? .black
            view
                .shadow(color: sc.opacity(0.95), radius: 0.5, x: 1, y: 1)
                .shadow(color: sc.opacity(0.95), radius: 0.5, x: -1, y: 1)
                .shadow(color: sc.opacity(0.95), radius: 0.5, x: 1, y: -1)
                .shadow(color: sc.opacity(0.95), radius: 0.5, x: -1, y: -1)
        } else {
            view
        }
    }

    /// 文字发光（已改为整行模糊光晕层，见 karaokeLine；此函数保留给其它装饰用）
    @ViewBuilder
    private func glowing<V: View>(_ view: V, glow: Color) -> some View {
        if glowEnabled {
            view
                .shadow(color: glow.opacity(0.85), radius: max(3, size * 0.35))
                .shadow(color: glow.opacity(0.45), radius: max(8, size * 0.9))
        } else {
            view
        }
    }

    /// 当前行进度 0…1：有逐字时间标签时逐字推进，否则整行线性填充（到下一行为止）
    private func lineProgress(_ line: LyricsLine, elapsed: Double, next: LyricsLine?) -> Double {
        LyricsDisplay.progress(line, elapsed: elapsed, next: next, songDuration: musicManager.songDuration)
    }

    private var progressColor: Color {
        if !progressColorHex.isEmpty, let c = Color(hexString: progressColorHex) { return c }
        // 显式设置了文字颜色（非默认白）→ 优先用自定义色；否则跟随专辑取色开关
        if colorHex.uppercased() != "#FFFFFF" { return mainColor }
        guard Defaults[.playerColorTinting] else { return mainColor }
        return Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.85)
    }

    private func currentIndex(_ lines: [LyricsLine], elapsed: Double) -> Int {
        var lo = 0
        var hi = lines.count - 1
        var ans = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].position <= elapsed {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    private func elapsedTime(at date: Date) -> Double {
        guard musicManager.isPlaying else { return musicManager.elapsedTime }
        let delta = date.timeIntervalSince(musicManager.timestampDate)
        let progressed = musicManager.elapsedTime + delta * musicManager.playbackRate
        return min(max(progressed, 0), max(musicManager.songDuration, 0))
    }
}

// MARK: - Color hex 互转（设置里 ColorPicker ⇆ Defaults 字符串）

extension Color {
    init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(
            .sRGB,
            red: Double((v >> 16) & 0xFF) / 255.0,
            green: Double((v >> 8) & 0xFF) / 255.0,
            blue: Double(v & 0xFF) / 255.0,
            opacity: 1)
    }

    var hexString: String? {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return String(format: "#%02X%02X%02X",
                      Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)),
                      Int(round(c.blueComponent * 255)))
    }
}
