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
    @State private var showAIPopover = false
    @State private var aiInput = ""
    @State private var aiBusy = false
    @State private var aiError: String?
    @State private var aiTitle: String?
    @State private var aiDue: String?
    @State private var aiTime: String?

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
                Button {
                    showAIPopover.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                        Text("AI")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAIPopover, arrowEdge: .bottom) { aiPopover }
                .help(L.t("AI 智能记事：贴文字 → 提取待办", "AI smart note: paste text → extract task"))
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
            .help(L.t("在弹出的小窗口里输入，保存后同步到系统备忘录", "Type in a small floating window"))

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

    // MARK: - AI 智能记事（E-01：贴文字 → 三键 JSON → 生成待办）

    @ViewBuilder
    private var aiPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("AI 智能记事", "AI smart note")).font(.system(size: 12, weight: .semibold))
            TextField(L.t("粘贴一段文字，例如群消息…", "Paste text, e.g. a chat message…"), text: $aiInput)
                .textFieldStyle(.roundedBorder)
                .frame(width: 320)
            HStack(spacing: 8) {
                Button(aiBusy ? L.t("提取中…", "Extracting…") : L.t("提取", "Extract")) { runAIExtract() }
                    .disabled(aiBusy || aiInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if aiBusy { ProgressView().controlSize(.small) }
            }
            if let aiError {
                Text(aiError).font(.system(size: 11)).foregroundStyle(.orange)
                    .frame(width: 320, alignment: .leading)
            }
            if let aiTitle {
                VStack(alignment: .leading, spacing: 4) {
                    Text(aiTitle).font(.system(size: 13, weight: .semibold))
                    Text(taskDetail()).font(.system(size: 11)).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button(L.t("生成待办", "Add to-do")) { addAITodo() }
                        Button(L.t("存为记事", "Save as note")) {
                            _ = store.add(aiTitle)
                            resetAI()
                            showAIPopover = false
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
    }

    private func taskDetail() -> String {
        let parts = [aiDue, aiTime].compactMap { $0 }
        return parts.isEmpty ? L.t("无日期/时间", "No date/time") : parts.joined(separator: " ")
    }

    private func runAIExtract() {
        let text = aiInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !aiBusy else { return }
        aiBusy = true
        aiError = nil
        aiTitle = nil
        FeatureRuntime.shared.syncConfig(.featureNotes)
        Task.detached(priority: .userInitiated) {
            let res = FeatureRuntime.shared.call(.featureNotes, ["op": "ai_summarize", "input": text])
            await MainActor.run {
                aiBusy = false
                if let res, (res["ok"] as? Bool) == true, let t = res["title"] as? String {
                    aiTitle = t
                    aiDue = res["dueDate"] as? String
                    aiTime = res["eventTime"] as? String
                } else {
                    aiError = L.t("提取失败：", "Extract failed: ") + ((res?["msg"] as? String) ?? "AI")
                }
            }
        }
    }

    private func addAITodo() {
        guard let title = aiTitle else { return }
        let due = Self.combine(due: aiDue, time: aiTime)
        TodoManager.shared.add(title, due: due)
        resetAI()
        showAIPopover = false
    }

    private func resetAI() {
        aiInput = ""
        aiTitle = nil
        aiDue = nil
        aiTime = nil
        aiError = nil
    }

    private static func combine(due: String?, time: String?) -> Date? {
        guard let due else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: due + " " + (time ?? "09:00"))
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
