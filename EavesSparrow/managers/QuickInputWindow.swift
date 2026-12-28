//
//  QuickInputWindow.swift
//  eavesparrow
//
//  小型输入浮窗：新建待办 / 快速记事用（出现在灵动岛下方；回车保存、Esc 取消）。
//  待办窗带提醒时间选项（快捷 chips + 自定义 DatePicker）。
//

import AppKit
import Defaults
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

    /// onSubmit(text, due)：due 仅待办可能有（小窗里选的提醒时间）；记事为 nil
    func show(kind: Kind, onSubmit: @escaping (String, Date?) -> Void) {
        hide()
        let width: CGFloat = 460
        let height: CGFloat = kind == .todo ? 210 : 138

        let view = QuickInputView(
            kind: kind,
            onHeight: { [weak self] h in self?.resize(to: h) },
            onSubmit: { [weak self] text, due in
                self?.hide()
                onSubmit(text, due)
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

        // SwiftUI 的焦点状态在这个小浮窗里不一定生效 → 把 AppKit 层的 NSTextField 设为 first responder（带重试）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.focusTextField(attempt: 0)
        }
    }

    private func focusTextField(attempt: Int) {
        guard let p = panel, let content = p.contentView else { return }
        if let tf = Self.findTextField(in: content) {
            // 正在编辑时 window.firstResponder 是 field editor（NSTextView，delegate 指向 tf）→ 已聚焦，停止重试
            let editing = (p.firstResponder as? NSTextView)?.delegate as? NSTextField === tf
            if editing { return }
            if p.isKeyWindow {
                p.makeFirstResponder(tf)
            } else if attempt > 0 {
                return   // 用户把焦点挪走了（点了别处/切走窗口）→ 不再抢回来
            }
        }
        guard attempt < 4 else { return }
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

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    /// 内容高度变化（记事窗弹出 AI 结果时）：保持顶边不动，向下长/缩
    private func resize(to height: CGFloat) {
        guard let p = panel else { return }
        var f = p.frame
        guard abs(f.height - height) > 0.5 else { return }
        let top = f.maxY
        f.origin.y = top - height
        f.size.height = height
        p.setFrame(f, display: true, animate: true)
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    private func makePanel(width: CGFloat, height: CGFloat) -> NSPanel {
        let p = QuickInputPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless],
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
        return p
    }
}

struct QuickInputView: View {
    let kind: QuickInputWindowController.Kind
    var onHeight: ((CGFloat) -> Void)? = nil
    let onSubmit: (String, Date?) -> Void
    let onCancel: () -> Void

    enum ReminderChoice: Hashable { case none, todayEvening, tomorrowMorning, tomorrowEvening, custom }

    @State private var text = ""
    @State private var choice: ReminderChoice = QuickInputView.defaultChoice
    @State private var customDate: Date = QuickInputView.nextMorning()
    @FocusState private var focused: Bool

    // 记事窗内嵌 AI 整理（与快速记事同一窗口）
    @State private var aiBusy = false
    @State private var aiError: String?
    @State private var aiTitle: String?
    @State private var aiDue: String?
    @State private var aiTime: String?

    /// 设置里的「默认提醒」→ 小窗预选
    static var defaultChoice: ReminderChoice {
        switch Defaults[.todoDefaultReminder] {
        case "todayEvening": return .todayEvening
        case "tomorrowMorning": return .tomorrowMorning
        case "tomorrowEvening": return .tomorrowEvening
        default: return .none
        }
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var icon: String { kind == .todo ? "checklist" : "pencil.line" }
    private var title: String {
        kind == .todo ? L.t("新建待办", "New to-do") : L.t("快速记事", "Quick note")
    }
    private var placeholder: String {
        kind == .todo
            ? L.t("待办内容…", "To-do text…")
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

            if kind == .todo {
                reminderRow
            } else {
                aiSection
            }

            HStack(spacing: 8) {
                if kind == .note {
                    Button {
                        runAI()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles")
                            Text(L.t("AI 整理", "AI extract"))
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(trimmed.isEmpty || aiBusy ? Color.white.opacity(0.35) : Color.white)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(trimmed.isEmpty || aiBusy)
                    .help(L.t("把上面的文字交给 AI 整理成待办（⌘↩）", "Let AI turn the text into a to-do (⌘↩)"))
                }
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
        .frame(width: 460, height: height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
        )
        .onExitCommand { onCancel() }
        .onAppear {
            onHeight?(height)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { focused = true }
        }
        .onChange(of: height) { _, h in onHeight?(h) }
    }

    // MARK: - AI 整理（记事窗内嵌）

    private var height: CGFloat {
        if kind == .todo { return 210 }
        return (aiBusy || aiTitle != nil || aiError != nil) ? 238 : 138
    }

    @ViewBuilder
    private var aiSection: some View {
        if aiBusy {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L.t("AI 整理中…", "Extracting with AI…"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        } else if let aiTitle {
            VStack(alignment: .leading, spacing: 6) {
                Text(aiTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(aiDetail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button(L.t("生成待办", "Add to-do")) { addAITodo() }
                    Button(L.t("存为记事", "Save as note")) { saveAINote() }
                    Button(L.t("重新整理", "Re-run")) { runAI() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            }
        } else if let aiError {
            Text(aiError)
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .lineLimit(2)
        }
    }

    private var aiDetail: String {
        let parts = [aiDue, aiTime].compactMap { $0 }
        return parts.isEmpty ? L.t("无日期/时间", "No date/time") : parts.joined(separator: " ")
    }

    private func runAI() {
        let t = trimmed
        guard !t.isEmpty, !aiBusy else { return }
        aiBusy = true
        aiError = nil
        aiTitle = nil
        aiDue = nil
        aiTime = nil
        FeatureRuntime.shared.syncConfig(.featureNotes)
        Task.detached(priority: .userInitiated) {
            let res = FeatureRuntime.shared.call(.featureNotes, ["op": "ai_summarize", "input": t])
            await MainActor.run {
                aiBusy = false
                if let res, (res["ok"] as? Bool) == true, let title = res["title"] as? String {
                    aiTitle = title
                    aiDue = res["dueDate"] as? String
                    aiTime = res["eventTime"] as? String
                } else {
                    aiError = L.t("AI 整理失败：", "AI failed: ") + ((res?["msg"] as? String) ?? "AI")
                }
            }
        }
    }

    private static func combine(due: String?, time: String?) -> Date? {
        guard let due else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: due + " " + (time ?? "09:00"))
    }

    private func addAITodo() {
        guard let title = aiTitle else { return }
        TodoManager.shared.add(title, due: Self.combine(due: aiDue, time: aiTime))
        onCancel()
    }

    private func saveAINote() {
        guard let title = aiTitle else { return }
        _ = QuickNoteStore.shared.add(title)
        onCancel()
    }

    // MARK: - 提醒设置（仅待办）

    private var reminderRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bell")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(L.t("提醒", "Remind"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                reminderChip(L.t("不提醒", "None"), .none)
                reminderChip(L.t("今天 18:00", "Today 18:00"), .todayEvening)
                reminderChip(L.t("明天 9:00", "Tomorrow 9:00"), .tomorrowMorning)
                reminderChip(L.t("明天 18:00", "Tomorrow 18:00"), .tomorrowEvening)
                reminderChip(L.t("自定义…", "Custom…"), .custom)
                Spacer(minLength: 0)
            }
            if choice == .custom {
                DatePicker("", selection: $customDate, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .padding(.leading, 2)
            }
        }
    }

    private func reminderChip(_ label: String, _ value: ReminderChoice) -> some View {
        Button {
            choice = value
        } label: {
            Text(label)
                .font(.system(size: 11, weight: choice == value ? .semibold : .regular))
                .foregroundStyle(choice == value ? Color.white : Color.white.opacity(0.75))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule().fill(choice == value
                        ? Color.accentColor.opacity(0.85)
                        : Color.white.opacity(0.08))
                )
        }
        .buttonStyle(PlainButtonStyle())
    }

    // MARK: - due 计算

    private static func nextMorning() -> Date {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private func resolvedDue() -> Date? {
        let cal = Calendar.current
        let now = Date()
        let today = cal.startOfDay(for: now)
        switch choice {
        case .none:
            return nil
        case .todayEvening:
            return cal.date(bySettingHour: 18, minute: 0, second: 0, of: now)
        case .tomorrowMorning:
            if let t = cal.date(byAdding: .day, value: 1, to: today) {
                return cal.date(bySettingHour: 9, minute: 0, second: 0, of: t)
            }
            return nil
        case .tomorrowEvening:
            if let t = cal.date(byAdding: .day, value: 1, to: today) {
                return cal.date(bySettingHour: 18, minute: 0, second: 0, of: t)
            }
            return nil
        case .custom:
            return customDate
        }
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        onSubmit(text, kind == .todo ? resolvedDue() : nil)
    }
}
