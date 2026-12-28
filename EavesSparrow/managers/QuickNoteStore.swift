//
//  QuickNoteStore.swift
//  eavesparrow
//
//  M3: 记事逻辑已移入特性插件 feature-notes（MacPluginKit，dylib）。
//  本文件 = 宿主侧门面（API 与抽取前一致）：经 FeatureRuntime JSON 调用插件。
//

import SwiftUI
import Defaults

struct QuickNote: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()
    var text: String
    var synced: Bool = false
}

@MainActor
final class QuickNoteStore: ObservableObject {
    static let shared = QuickNoteStore()

    @Published private(set) var notes: [QuickNote] = []
    @Published var lastError: String?

    private static let iso = ISO8601DateFormatter()

    /// 本地存储目录（设置里「Reveal local storage folder」用）
    var storageFolderURL: URL { FeatureRuntime.shared.dataDir(for: .featureNotes) }

    private init() { reload() }

    func reload() {
        guard let res = FeatureRuntime.shared.call(.featureNotes, ["op": "load"]),
              let arr = res["notes"] as? [[String: Any]] else {
            if !notes.isEmpty { notes = [] }
            lastError = nil
            return
        }
        notes = arr.compactMap { d in
            guard let idS = d["id"] as? String, let id = UUID(uuidString: idS),
                  let text = d["text"] as? String else { return nil }
            let date = (d["date"] as? String).flatMap { Self.iso.date(from: $0) } ?? Date()
            return QuickNote(id: id, date: date, text: text, synced: (d["synced"] as? Bool) ?? false)
        }
        if Defaults[.notesSyncToNotesApp] && notes.contains(where: { !$0.synced }) {
            lastError = "Notes sync failed"
        } else {
            lastError = nil
        }
    }

    @discardableResult
    func add(_ text: String) -> Bool {
        let willSync = Defaults[.notesSyncToNotesApp]
        Task.detached(priority: .utility) { [weak self] in
            FeatureRuntime.shared.syncConfig(.featureNotes)
            _ = FeatureRuntime.shared.call(.featureNotes, ["op": "add", "text": text])
            await MainActor.run { self?.reload() }
        }
        return willSync
    }

    func delete(_ note: QuickNote) {
        _ = FeatureRuntime.shared.call(.featureNotes, ["op": "delete", "id": note.id.uuidString])
        reload()
    }

    /// 重试所有未同步的条目
    func retryUnsynced() {
        Task.detached(priority: .utility) { [weak self] in
            FeatureRuntime.shared.syncConfig(.featureNotes)
            _ = FeatureRuntime.shared.call(.featureNotes, ["op": "retry_unsynced"])
            await MainActor.run { self?.reload() }
        }
    }
}
