//
//  NotesViews.swift
//  eavesparrow
//
//  Stage 4 / C3：刘海「笔记」tab —— 快速记事列表 + 输入条；每条同步写入系统「备忘录」。
//

import Defaults
import SwiftUI

struct NotesView: View {
    @ObservedObject private var store = QuickNoteStore.shared
    @Default(.notesSyncToNotesApp) private var syncEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "pencil.line")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(L.t("记事", "Notes"))
                    .font(.system(size: 12, weight: .semibold))
                Text("\(store.notes.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                if !syncEnabled {
                    Text(L.t("仅本地保存", "Local only"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else if let err = store.lastError {
                    Button(L.t("同步失败 · 重试", "Sync failed · retry")) {
                        store.retryUnsynced()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .help(err)
                } else {
                    Text(L.t("已同步到备忘录", "Synced to Notes"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                QuickInputWindowController.shared.show(kind: .note) { text, _ in
                    _ = store.add(text)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                    Text(L.t("写一条记事…", "Write a note…"))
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
            .help(L.t("在弹出的小窗口里输入；可一键 AI 整理成待办，保存后同步到系统备忘录", "Type in a small floating window; AI can turn it into a to-do"))

            if store.notes.isEmpty {
                Spacer()
                Text(L.t("还没有记事 —— 在上面写一条", "No notes yet — write one above"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 3) {
                        ForEach(store.notes.prefix(60)) { note in
                            row(note)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func row(_ note: QuickNote) -> some View {
        HStack(spacing: 8) {
            Text(note.text.replacingOccurrences(of: "\n", with: " ⏎ "))
                .font(.system(size: 12))
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.92))
            Spacer(minLength: 4)
            Image(systemName: !syncEnabled ? "internaldrive" : (note.synced ? "checkmark.circle" : "exclamationmark.circle"))
                .font(.system(size: 11))
                .foregroundStyle(syncEnabled && !note.synced ? Color.orange : Color.secondary)
                .help(!syncEnabled ? L.t("仅保存在本地", "Saved locally only") : (note.synced ? L.t("已在备忘录", "In Notes") : L.t("未同步到备忘录", "Not synced")))
            Text(Self.timeString(note.date))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
            Button {
                store.delete(note)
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

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static func timeString(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return timeFormatter.string(from: d) }
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f.string(from: d)
    }
}
