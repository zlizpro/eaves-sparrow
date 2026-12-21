//
//  QuickNoteStore.swift
//  yanque
//
//  Stage 4 / C3：快速记事 —— 存本地 JSON 列表 + 每条同步写入系统「备忘录」App（文件夹「檐雀」）。
//  （AppleScript 需用户允许自动化访问备忘录，首次会弹系统授权）
//

import AppKit
import Defaults
import SwiftUI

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

    private let fm = FileManager.default
    private var dir: URL {
        fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Yanque/Notes", isDirectory: true)
    }
    private var storeURL: URL { dir.appendingPathComponent("notes.json") }

    /// 本地存储目录（设置里「Reveal local storage folder」用）
    var storageFolderURL: URL { dir }

    private init() { load() }

    /// 保存一条记事：插到列表顶部 + 写 JSON + 尝试同步到系统备忘录
    @discardableResult
    func add(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        var note = QuickNote(text: t)
        note.synced = Defaults[.notesSyncToNotesApp] ? syncToNotesApp(note) : false
        notes.insert(note, at: 0)
        if notes.count > 500 { notes = Array(notes.prefix(500)) }
        save()
        NSLog("[notes] added synced=%d err=%@", note.synced ? 1 : 0, lastError ?? "-")
        return note.synced
    }

    func delete(_ note: QuickNote) {
        notes.removeAll { $0.id == note.id }
        save()
    }

    /// 重试所有未同步的条目
    func retryUnsynced() {
        guard Defaults[.notesSyncToNotesApp] else { return }
        for i in notes.indices where !notes[i].synced {
            notes[i].synced = syncToNotesApp(notes[i])
        }
        save()
    }

    /// 写入系统「备忘录」App：文件夹「檐雀」里新建一条（时间 + 正文）
    private func syncToNotesApp(_ note: QuickNote) -> Bool {
        let body = Self.htmlBody(for: note)
        let esc = body
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let rawFolder = Defaults[.notesFolderName].trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = rawFolder.isEmpty ? "檐雀" : rawFolder
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let src = """
        tell application "Notes"
            if not (exists folder "\(folder)") then
                make new folder with properties {name:"\(folder)"}
            end if
            make new note at folder "\(folder)" with properties {body:"\(esc)"}
        end tell
        """
        guard let script = NSAppleScript(source: src) else {
            lastError = "AppleScript unavailable"
            return false
        }
        var err: NSDictionary?
        script.executeAndReturnError(&err)
        if let err {
            lastError = (err[NSAppleScript.errorMessage] as? String) ?? "Notes sync failed"
            return false
        }
        lastError = nil
        return true
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    private static func htmlBody(for note: QuickNote) -> String {
        let esc = note.text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
        return "<div><b>\(timeFormatter.string(from: note.date))</b> · 檐雀</div><div>\(esc)</div>"
    }

    // MARK: - persistence

    private func load() {
        guard let data = try? Data(contentsOf: storeURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let list = try? dec.decode([QuickNote].self, from: data) { notes = list }
    }

    private func save() {
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(notes) { try? data.write(to: storeURL, options: .atomic) }
    }
}
