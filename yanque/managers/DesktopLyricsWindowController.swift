//
//  DesktopLyricsWindowController.swift
//  yanque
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

@MainActor
final class DesktopLyricsWindowController: NSObject {
    static let shared = DesktopLyricsWindowController()

    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()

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

        syncVisibility(enabled: Defaults[.lyricsDesktopEnabled])
    }

    private func syncVisibility(enabled: Bool) {
        if enabled {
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

    private func ensureWindow() -> NSWindow {
        if let w = window { return w }
        let hosting = NSHostingView(rootView: DesktopLyricsHostView())
        hosting.frame = NSRect(x: 0, y: 0, width: 600, height: 110)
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
        w.collectionBehavior = [.canJoinAllSpaces, .stationary]
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.acceptsMouseMovedEvents = true
        applySharingType(hide: Defaults[.lyricsDesktopHideInScreenShot])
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
    @State private var hovering = false

    private var size: CGFloat { CGFloat(fontSize) }

    /// 有歌词在显示、加载中或正在播放时才画胶囊；否则透明（不显示空黑条）
    private var hasContent: Bool {
        if let lines = lyricsManager.lyrics?.lines, !lines.isEmpty { return true }
        return lyricsManager.isLoading || musicManager.isPlaying
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1)) { timeline in
            Group {
                if hasContent {
                    content(elapsed: elapsedTime(at: timeline.date))
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: max(12, size / 2), style: .continuous)
                                .fill(Color.black.opacity(0.62))
                        )
                } else {
                    Color.clear
                }
            }
            .frame(width: 600, height: 110, alignment: .center)
        }
        .opacity(mouseHide && hovering ? 0 : 1)
        .animation(.easeInOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private func content(elapsed: Double) -> some View {
        if let lines = lyricsManager.lyrics?.lines, !lines.isEmpty {
            let idx = currentIndex(lines, elapsed: elapsed)
            let line = lines[idx]
            let next: LyricsLine? = idx + 1 < lines.count ? lines[idx + 1] : nil
            VStack(spacing: size / 3.2) {
                karaokeLine(line, elapsed: elapsed, next: next)
                if showNext, let next, !next.content.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(next.content)
                        .font(.system(size: size * 0.62, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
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
        ZStack(alignment: .leading) {
            Text(line.content)
                .foregroundStyle(.white.opacity(0.45))
            Text(line.content)
                .foregroundStyle(progressColor)
                .mask(alignment: .leading) {
                    GeometryReader { g in
                        Rectangle()
                            .frame(width: g.size.width * progress, height: g.size.height, alignment: .leading)
                    }
                }
        }
        .font(.system(size: size, weight: .bold))
        .lineLimit(1)
    }

    /// 当前行进度 0…1：有逐字时间标签时逐字推进，否则整行线性填充（到下一行为止）
    private func lineProgress(_ line: LyricsLine, elapsed: Double, next: LyricsLine?) -> Double {
        let rel = elapsed - line.position
        let n = Double(max(line.content.count, 1))
        if let timetag = line.attachments.timetag, !timetag.tags.isEmpty {
            let tags = timetag.tags.sorted { $0.time < $1.time }
            if rel <= tags[0].time { return 0 }
            var frac = Double(tags[0].index) / n
            for i in 0..<tags.count where tags[i].time <= rel {
                let cur = tags[i]
                let fracCur = Double(cur.index) / n
                if i + 1 < tags.count {
                    let nxt = tags[i + 1]
                    let span = max(nxt.time - cur.time, 0.001)
                    let t = min(max((rel - cur.time) / span, 0), 1)
                    frac = fracCur + Double(nxt.index - cur.index) / n * t
                } else {
                    frac = fracCur
                }
            }
            return min(max(frac, 0), 1)
        }

        let dur: Double
        if let d = line.attachments.timetag?.duration, d > 0 {
            dur = d
        } else if let next, next.position > line.position {
            dur = next.position - line.position
        } else {
            dur = max(2.0, musicManager.songDuration - line.position)
        }
        return min(max(rel / dur, 0), 1)
    }

    private var progressColor: Color {
        guard Defaults[.playerColorTinting] else { return .white }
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
