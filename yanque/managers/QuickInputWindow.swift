//
//  QuickInputWindow.swift
//  yanque
//
//  小型输入浮窗：新建待办 / 快速记事用（Spotlight 风格，出现在灵动岛下方；回车保存、Esc 取消）。
//

import AppKit
import SwiftUI

final class QuickInputPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickInputWindowController {
    static let shared = QuickInputWindowController()

    enum Kind { case todo, note }

    private var panel: NSPanel?

    private init() {}

    func show(kind: Kind, onSubmit: @escaping (String) -> Void) {
        hide()
        let width: CGFloat = 440
        let height: CGFloat = 138

        let view = QuickInputView(
            kind: kind,
            onSubmit: { [weak self] text in
                self?.hide()
                onSubmit(text)
            },
            onCancel: { [weak self] in
                self?.hide()
            }
        )
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let p = makePanel(width: width, height: height)
        p.contentView = host
        panel = p

        // 出现在灵动岛展开区域下方，水平居中
        let screen = NSScreen.main ?? NSScreen.screens.first!
        let sf = screen.frame
        let x = sf.midX - width / 2
        let y = sf.maxY - 196 - height
        p.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)

        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)

        // SwiftUI FocusState 在这个小浮窗里不接键盘焦点 → 直接把 AppKit 层的 NSTextField 设为 first responder（带重试）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.focusTextField(attempt: 0)
        }
    }

    private func focusTextField(attempt: Int) {
        guard let p = panel, let content = p.contentView else { return }
        if let tf = Self.findTextField(in: content) {
            // 正在编辑时 window.firstResponder 是 field editor（NSTextView，delegate 指向 tf）
            let editing = (p.firstResponder as? NSTextView)?.delegate as? NSTextField === tf
            if !editing {
                p.makeFirstResponder(tf)
                NSLog("[quickInput] makeFirstResponder attempt=%d", attempt)
            }
        }
        // SwiftUI 可能在下一轮渲染时把焦点改回去 → 多试几次（约 0.8s）
        guard attempt < 8 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.focusTextField(attempt: attempt + 1)
        }
    }

    private static func findTextField(in view: NSView) -> NSTextField? {
        if let tf = view as? NSTextField { return tf }
        for sub in view.subviews {
            if let f = findTextField(in: sub) { return f }
        }
        return nil
    }

    private static func describe(_ view: NSView) -> String {
        var out = String(describing: type(of: view))
        if !view.subviews.isEmpty {
            out += "[" + view.subviews.map { describe($0) }.joined(separator: ",") + "]"
        }
        return out
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    private func makePanel(width: CGFloat, height: CGFloat) -> NSPanel {
        let p = QuickInputPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.appearance = NSAppearance(named: .darkAqua)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        return p
    }
}

struct QuickInputView: View {
    let kind: QuickInputWindowController.Kind
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var icon: String { kind == .todo ? "checklist" : "pencil.line" }
    private var title: String {
        kind == .todo ? L.t("新建待办", "New to-do") : L.t("快速记事", "Quick note")
    }
    private var placeholder: String {
        kind == .todo
            ? L.t("待办内容，可带时间：明天 9:00、12/25 9:00、18:30", "To-do text, optional time: tomorrow 9:00")
            : L.t("记一条，保存后同步到系统备忘录", "Write a note — saves to Notes")
    }
    private var hint: String {
        kind == .todo ? L.t("回车保存 · Esc 取消", "Return to save · Esc to cancel")
                      : L.t("回车保存并写入备忘录 · Esc 取消", "Return saves to Notes · Esc cancels")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(hint)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(.white)
                .focused($focused)
                .onSubmit { submit() }
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.09)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.08), lineWidth: 0.5))

            HStack(spacing: 8) {
                Spacer()
                Button(L.t("取消", "Cancel")) { onCancel() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                Button(L.t("保存", "Save")) { submit() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(trimmed.isEmpty ? Color.white.opacity(0.35) : Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.accentColor.opacity(trimmed.isEmpty ? 0.25 : 0.9)))
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 440, height: 138, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
        )
        .onExitCommand { onCancel() }
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        onSubmit(text)
    }
}
