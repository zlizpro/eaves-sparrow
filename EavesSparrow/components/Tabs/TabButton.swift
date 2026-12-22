//
//  TabButton.swift
//  eavesparrow
//
//  Created by Hugo Persson on 2024-08-24.
//

import SwiftUI

/// 悬停时在控件正下方浮出的文字提示（tab / 投屏 / 设置 共用）
struct HoverTipModifier: ViewModifier {
    let text: String
    var fontSize: CGFloat = 12
    var alignTrailing: Bool = false
    var enabled: Bool = true

    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering = $0 }
            .overlay(alignment: alignTrailing ? .bottomTrailing : .bottom) {
                if hovering && enabled {
                    Text(text)
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(.white.opacity(0.96))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(white: 0.12).opacity(0.95)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
                        .fixedSize()
                        .offset(y: fontSize + 9)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                }
            }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

extension View {
    /// 悬停提示：`alignTrailing: true` 用于靠右边缘的按钮，避免提示超出窗口右侧
    func hoverTip(_ text: String, fontSize: CGFloat = 12, alignTrailing: Bool = false, enabled: Bool = true) -> some View {
        modifier(HoverTipModifier(text: text, fontSize: fontSize, alignTrailing: alignTrailing, enabled: enabled))
    }
}

struct TabButton: View {
    let label: String
    let icon: String
    let selected: Bool
    let onClick: () -> Void

    var body: some View {
        Button(action: onClick) {
            Image(systemName: icon)
                .padding(.horizontal, 10)
                .contentShape(Capsule())
        }
        .buttonStyle(PlainButtonStyle())
        .hoverTip(label)
        .help(label)
    }
}

#Preview {
    TabButton(label: "主页", icon: "tray.fill", selected: true) {
        print("Tapped")
    }
}
