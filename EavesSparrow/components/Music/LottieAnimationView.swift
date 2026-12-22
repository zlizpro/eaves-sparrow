//
//  LottieAnimationContainer.swift
//  eavesparrow
//
//  Created by Richard Kunkli on 2024. 10. 29..
//

import SwiftUI

/// 刘海收起时音乐实时活动旁的律动动画（本地 SwiftUI 绘制，无第三方 Lottie 依赖）。
struct LottieAnimationContainer: View {
    @ObservedObject private var musicManager = MusicManager.shared

    var body: some View {
        DefaultVisualizerBars(isPlaying: musicManager.isPlaying)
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
