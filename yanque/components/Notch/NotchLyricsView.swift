//
//  NotchLyricsView.swift
//  yanque
//
//  主页歌词区：多行同步歌词（当前行高亮 + 上下行淡出 + 自动跟随）
//

import Defaults
import LyricsCore
import SwiftUI

struct NotchLyricsView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var lyricsManager = LyricsManager.shared
    @Default(.lyricsFontSize) private var lyricsFontSize: Double
    let width: CGFloat

    /// 字号 clamp 在 11...15（18 会挤压进度条/控制键）
    private var fontSize: CGFloat { CGFloat(min(max(lyricsFontSize, 11), 15)) }
    /// 单行高度（3 行窗口 ≈ (字号 + 5) × 3）
    private var rowHeight: CGFloat { fontSize + 5 }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25)) { timeline in
            let elapsed = elapsedTime(at: timeline.date)
            content(elapsed: elapsed)
                .frame(width: width, height: rowHeight * 3, alignment: .leading)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.06),
                            .init(color: .black, location: 0.94),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom)
                )
                .opacity(musicManager.isPlaying ? 1 : 0.65)
        }
    }

    /// 当前行颜色：开启「玩家色彩着色」时用封面主色（提亮到可读），否则白色
    private var currentLineColor: Color {
        guard Defaults[.playerColorTinting] else { return .white }
        return Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.85)
    }

    private func elapsedTime(at date: Date) -> Double {
        guard musicManager.isPlaying else { return musicManager.elapsedTime }
        let delta = date.timeIntervalSince(musicManager.timestampDate)
        let progressed = musicManager.elapsedTime + delta * musicManager.playbackRate
        return min(max(progressed, 0), max(musicManager.songDuration, 0))
    }

    @ViewBuilder
    private func content(elapsed: Double) -> some View {
        let lines = lyricsManager.lyrics?.lines ?? []
        if lines.isEmpty {
            Text(statusText)
                .font(.system(size: fontSize))
                .foregroundStyle(.gray.opacity(0.7))
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            let idx = currentIndex(lines, elapsed: elapsed)
            let start = max(0, idx - 1)
            let end = min(lines.count, idx + 2)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(start..<end, id: \.self) { i in
                    let isCurrent = i == idx
                    Text(lines[i].content.isEmpty ? " " : lines[i].content)
                        .font(.system(size: fontSize))
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .foregroundStyle(isCurrent ? currentLineColor : Color.white.opacity(0.38))
                        .lineLimit(1)
                        .frame(height: rowHeight, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .animation(.easeInOut(duration: 0.25), value: idx)
        }
    }

    private var statusText: String {
        if lyricsManager.isLoading { return "Loading lyrics…" }
        return "No lyrics"
    }

    /// 当前行：最后一条 position ≤ elapsed 的歌词（还没唱到第一句时取第 0 行）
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
}
