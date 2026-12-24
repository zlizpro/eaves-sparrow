//
//  FloatingCodePanel.swift
//  eavesparrow
//
//  验证码悬浮窗：172×104 无边框 NSPanel 单例（不抢焦点、level 高于刘海窗 27）。
//  - 出现在鼠标光标附近（自动贴边不出屏）
//  - 内容：来源徽标 / 验证码大字（点击 = 逐字直输）/ 提示行 / 复制按钮 / 左上红点关闭
//  - 新验证码到来：原地替换内容 + 重新定位 + 重置 10 分钟自动关闭计时
//  - 「自动回车」开启时：直输后自动按 Return
//

import AppKit
import SwiftUI

// MARK: - SwiftUI 内容

private enum FloatL10n {
    static var isZH: Bool { (Locale.preferredLanguages.first ?? "en").hasPrefix("zh") }
    static func t(_ zh: String, _ en: String) -> String { isZH ? zh : en }
}

struct FloatingCodeView: View {
    let code: String
    let source: String
    let onClose: () -> Void
    let onCopy: () -> Void
    let onDirectType: () -> Void

    private var pillText: String {
        let lower = source.lowercased()
        if lower.contains("imessage") || lower.contains("messages") || lower.contains("sms") { return "iMessage" }
        if lower.contains("mail") { return "Mail" }
        return source
    }

    private var pillBG: Color {
        let lower = source.lowercased()
        if lower.contains("imessage") || lower.contains("messages") || lower.contains("sms") {
            return Color(red: 0.91, green: 0.945, blue: 1.0)
        }
        if lower.contains("mail") { return Color(red: 1.0, green: 0.918, blue: 0.859) }
        return Color.primary.opacity(0.08)
    }

    private var pillFG: Color {
        let lower = source.lowercased()
        if lower.contains("imessage") || lower.contains("messages") || lower.contains("sms") {
            return Color(red: 0.04, green: 0.42, blue: 1.0)
        }
        if lower.contains("mail") { return Color(red: 0.76, green: 0.35, blue: 0.0) }
        return .secondary
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))

            VStack(spacing: 0) {
                Button(action: onDirectType) {
                    Text(code)
                        .font(.system(size: 28, weight: .bold))
                        .monospacedDigit()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .buttonStyle(.plain)
                .padding(.top, 18)

                Text(FloatL10n.t("点验证码直接输入，或复制后粘贴", "Tap the code to type, or Copy"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.top, 2)

                Spacer(minLength: 0)

                actionButton(FloatL10n.t("复制", "Copy"), systemImage: "doc.on.doc", action: onCopy, primary: true)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }

            // 来源徽标（右上）
            VStack {
                HStack {
                    Spacer()
                    Text(pillText)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(pillFG)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(pillBG))
                }
                Spacer()
            }
            .padding(.top, 7)
            .padding(.trailing, 9)

            // 关闭红点（左上）
            VStack {
                HStack {
                    Button(action: onClose) {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.37, blue: 0.34))
                            .frame(width: 12, height: 12)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(FloatL10n.t("关闭", "Close"))
                    Spacer()
                }
                Spacer()
            }
            .padding(.top, 9)
            .padding(.leading, 9)
        }
        .frame(width: 172, height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func actionButton(_ title: String, systemImage: String?,
                              action: @escaping () -> Void, primary: Bool = false) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 10))
                }
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 26)
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(primary ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color.primary.opacity(primary ? 0 : 0.12), lineWidth: 1)
        )
        .foregroundColor(primary ? .white : .primary)
    }
}

// MARK: - NSPanel

/// 非 key 面板里让第一下点击直接命中控件（AppKit 默认会把首击吞掉只用于「激活窗口」）。
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class FloatingCodePanel: NSPanel {
    // 不能成为 key window：点击面板不能把檐雀变成前台（否则 CGEvent 直输会打到面板自己，
    // 而不是用户点验证码之前正在输入的那个 App）。点击靠 FirstMouseHostingView.acceptsFirstMouse 生效。
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - 单例控制器

final class FloatingCodePanelController {
    static let shared = FloatingCodePanelController()
    static let panelSize = NSSize(width: 172, height: 104)
    static let lifetime: TimeInterval = 600

    private(set) var panel: FloatingCodePanel?
    private var hosting: FirstMouseHostingView<FloatingCodeView>?
    private var closeTimer: Timer?
    private(set) var currentCode: String?
    /// 动作日志钩子（调试/诊断用；测试不设置）
    var onAction: ((String) -> Void)?

    private init() {}

    var isVisible: Bool { panel?.isVisible ?? false }

    /// 展示悬浮窗（可在任意线程调用；内部切主线程）。
    func show(code: String, source: String, autoEnter: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.showOnMain(code: code, source: source, autoEnter: autoEnter)
        }
    }

    private func showOnMain(code: String, source: String, autoEnter: Bool) {
        let panel = ensurePanel()
        currentCode = code

        let view = FloatingCodeView(
            code: code,
            source: source,
            onClose: { [weak self] in self?.close() },
            onCopy: { [weak self] in
                MessAutoDelivery.copyToClipboard(code)
                self?.close()
            },
            onDirectType: { [weak self] in
                if let self {
                    let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "-"
                    self.onAction?("directType trusted=\(MessAutoDelivery.isAccessibilityTrusted) panelKey=\(self.panel?.isKeyWindow ?? false) appActive=\(NSApp.isActive) front=\(front)")
                }
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    MessAutoDelivery.typeText(code)
                    if autoEnter {
                        usleep(60_000)
                        MessAutoDelivery.pressReturn()
                    }
                    self?.close()
                }
            }
        )
        if let hosting {
            hosting.rootView = view
        } else {
            let h = FirstMouseHostingView(rootView: view)
            h.frame = NSRect(origin: .zero, size: Self.panelSize)
            panel.contentView = h
            hosting = h
        }

        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(cursor) } ?? NSScreen.main
        if let screen {
            let frame = Self.panelFrame(near: cursor, screenFrame: screen.visibleFrame, size: Self.panelSize)
            panel.setFrameOrigin(frame.origin)
        }
        panel.orderFrontRegardless()
        scheduleAutoClose()
    }

    /// 关闭悬浮窗（可在任意线程调用）。
    func close() {
        DispatchQueue.main.async { [weak self] in self?.closeOnMain() }
    }

    private func closeOnMain() {
        onAction?("close")
        closeTimer?.invalidate()
        closeTimer = nil
        panel?.orderOut(nil)
        currentCode = nil
    }

    private func scheduleAutoClose() {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: Self.lifetime, repeats: false) { [weak self] _ in
            self?.closeOnMain()
        }
    }

    private func ensurePanel() -> FloatingCodePanel {
        if let panel { return panel }
        let p = Self.makePanel()
        self.panel = p
        return p
    }

    static func makePanel() -> FloatingCodePanel {
        let p = FloatingCodePanel(contentRect: NSRect(origin: .zero, size: panelSize),
                                  styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered,
                                  defer: false)
        p.level = .popUpMenu          // 高于檐雀刘海窗（layer 27）
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return p
    }

    /// 悬浮窗位置：光标右下 14pt，贴边自动翻转/内收，不出屏。纯函数便于测试。
    static func panelFrame(near cursor: NSPoint, screenFrame: NSRect,
                           size: NSSize = panelSize, gap: CGFloat = 14, margin: CGFloat = 8) -> NSRect {
        var x = cursor.x + gap
        var y = cursor.y - size.height - gap
        if x + size.width > screenFrame.maxX - margin { x = cursor.x - size.width - gap }
        if y < screenFrame.minY + margin { y = cursor.y + gap }
        let minX = screenFrame.minX + margin
        let maxX = screenFrame.maxX - size.width - margin
        let minY = screenFrame.minY + margin
        let maxY = screenFrame.maxY - size.height - margin
        x = max(minX, min(maxX, x))
        y = max(minY, min(maxY, y))
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}
