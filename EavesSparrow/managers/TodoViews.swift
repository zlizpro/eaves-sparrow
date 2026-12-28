//
//  TodoViews.swift
//  eavesparrow
//
//  Stage 4 / C2：刘海「待办」tab —— 系统 Reminders 列表、勾选完成、快速添加、删除。
//

import Defaults
import EventKit
import SwiftUI

struct TodoView: View {
    @ObservedObject private var todo = TodoManager.shared
    @State private var editingDue: TodoItem?
    @State private var dueDraft = Date()
    @Default(.todoShowCompleted) private var showCompleted

    private var visibleItems: [TodoItem] {
        showCompleted ? todo.items : todo.items.filter { !$0.isCompleted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "checklist")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(L.t("待办", "To-do"))
                    .font(.system(size: 12, weight: .semibold))
                Text("\(todo.items.filter { !$0.isCompleted }.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                if todo.loading {
                    ProgressView().controlSize(.mini)
                }
            }

            if !todo.hasAccess {
                accessPrompt
            } else {
                addRow
                if visibleItems.isEmpty {
                    Spacer()
                    Text(L.t("没有待办 —— 在上面输入一条，回车添加", "No to-dos — type above and press Return to add"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 3) {
                            ForEach(visibleItems.prefix(80)) { item in
                                row(item)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .task { await todo.requestAccessIfNeeded() }
    }

    private var accessPrompt: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "checklist")
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.35))
            Text(L.t("需要「提醒事项」权限才能显示待办", "Reminders access is required to show to-dos"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if todo.authorization == .notDetermined {
                Button(L.t("允许访问", "Allow access")) {
                    Task { await todo.requestAccessIfNeeded() }
                }
                .controlSize(.small)
            } else {
                Button(L.t("打开系统设置", "Open System Settings")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var addRow: some View {
        Button {
            QuickInputWindowController.shared.show(kind: .todo) { text, due in
                _ = todo.add(text, due: due)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.green)
                Text(L.t("新建待办…", "New to-do…"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .help(L.t("在弹出的小窗口里输入（支持「明天 9:00」这类时间）", "Type in a small floating window"))
    }

    @ViewBuilder
    private func row(_ item: TodoItem) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await todo.toggle(item) }
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(item.isCompleted ? Color.green : Color.white.opacity(0.5))
            }
            .buttonStyle(.plain)

            Text(item.title)
                .font(.system(size: 12))
                .strikethrough(item.isCompleted)
                .foregroundStyle(item.isCompleted ? Color.secondary : Color.white.opacity(0.92))
                .lineLimit(1)
            Spacer(minLength: 4)
            if let due = item.due {
                Text(Self.dueString(due))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(due < Date() && !item.isCompleted ? Color.orange : Color.secondary)
            }
            Button {
                dueDraft = item.due ?? Self.defaultDue()
                editingDue = item
            } label: {
                Image(systemName: item.due == nil ? "clock" : "clock.badge.checkmark")
                    .font(.system(size: 11))
                    .foregroundStyle(item.due == nil ? Color.white.opacity(0.4) : Color.accentColor)
            }
            .buttonStyle(.plain)
            .help(L.t("设置提醒时间", "Set reminder time"))
            .popover(item: $editingDue) { editing in
                dueEditor(editing)
            }
            Button {
                Task { await todo.delete(item) }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return f
    }()

    private static func dueString(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "今天 " + timeString(d) }
        if cal.isDateInTomorrow(d) { return "明天 " + timeString(d) }
        if cal.isDateInYesterday(d) { return "昨天" }
        return dateFormatter.string(from: d)
    }

    @ViewBuilder
    private func dueEditor(_ item: TodoItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L.t("提醒时间", "Reminder time"))
                .font(.system(size: 12, weight: .semibold))
            DatePicker("", selection: $dueDraft, displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .datePickerStyle(.compact)
            HStack(spacing: 8) {
                Button(L.t("清除", "Clear")) {
                    editingDue = nil
                    Task { await todo.setDue(item, due: nil) }
                }
                Spacer()
                Button(L.t("取消", "Cancel")) {
                    editingDue = nil
                }
                Button(L.t("确定", "Set")) {
                    let d = dueDraft
                    editingDue = nil
                    Task { await todo.setDue(item, due: d) }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .frame(width: 260)
    }

    /// 默认提醒：今天的下一个整点（已过 21 点则明天 9:00）
    private static func defaultDue() -> Date {
        let cal = Calendar.current
        let now = Date()
        if let next = cal.date(bySetting: .minute, value: 0, of: now.addingTimeInterval(3600)) {
            if cal.component(.hour, from: next) < 22 { return next }
        }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static func timeString(_ d: Date) -> String { timeFormatter.string(from: d) }
}
