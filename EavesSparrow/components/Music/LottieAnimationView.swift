//
//  LottieAnimationContainer.swift
//  eavesparrow
//
//  Created by Richard Kunkli on 2024. 10. 29..
//

import SwiftUI
import Defaults

struct LottieAnimationContainer: View {
    @Default(.selectedVisualizer) var selectedVisualizer
    @ObservedObject private var musicManager = MusicManager.shared

    var body: some View {
        if let custom = selectedVisualizer {
            LottieView(url: custom.url, speed: custom.speed, loopMode: .loop)
        } else {
            // 默认内置律动条：原先默认从 assets9.lottiefiles.com 远程拉 Lottie（依赖外网 +
            // 持续解码耗电）。改成本地 SwiftUI 绘制，离线可用、空闲不耗电。
            DefaultVisualizerBars(isPlaying: musicManager.isPlaying)
        }
    }
}

/// Four tiny bars bouncing on a sine wave; flat (and timeline paused) when nothing plays.
private struct DefaultVisualizerBars: View {
    let isPlaying: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let phase = t * (2.2 + Double(i) * 0.7) + Double(i) * 1.1
                    let h: CGFloat = isPlaying ? 4 + 8 * abs(sin(phase)) : 4
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 2, height: h)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

#Preview {
    LottieAnimationContainer()
}
