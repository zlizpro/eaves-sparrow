//
//  ClipboardMonitor.swift
//  yanque
//
//  Stage 4 / C1：剪贴板历史（照 Maccy 思路：NSPasteboard.changeCount 轮询 → 捕获文本/图片/文件 → JSON 持久化）。
//  存储：~/Library/Application Support/Yanque/Clipboard/items.json（图片另存 images/<uuid>.png）
//

import AppKit
import Combine
import Defaults

struct ClipboardItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()
    var kind: String            // "text" | "image" | "files"
    var text: String? = nil
    var files: [String]? = nil
    var imageFile: String? = nil
    var pinned: Bool = false

    var snippet: String {
        switch kind {
        case "text": return (text ?? "").replacingOccurrences(of: "\n", with: " ⏎ ")
        case "files": return (files ?? []).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        case "image": return L.t("图片", "Image")
        default: return ""
        }
    }

    var iconName: String {
        switch kind {
        case "image": return "photo"
        case "files": return "folder"
        default: return "doc.on.doc"
        }
    }
}

final class ClipboardMonitor: ObservableObject {
    static let shared = ClipboardMonitor()

    @Published private(set) var items: [ClipboardItem] = []
    /// 历史上限（设置 → 剪贴板）
    var maxItems: Int { max(10, Defaults[.clipboardMaxItems]) }

    /// 存储文件夹（设置里「Reveal storage folder」用）
    var storageFolderURL: URL { baseDir }

    /// 显示顺序：置顶在前（各自按最近顺序），其余按时间倒序
    var displayItems: [ClipboardItem] {
        items.filter { $0.pinned } + items.filter { !$0.pinned }
    }

    private var timer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var ignoreChangeCount = -1

    private let fm = FileManager.default
    private var baseDir: URL {
        fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Yanque/Clipboard", isDirectory: true)
    }
    private var storeURL: URL { baseDir.appendingPathComponent("items.json") }
    private var imageDir: URL { baseDir.appendingPathComponent("images", isDirectory: true) }

    private init() { load() }

    func start() {
        guard timer == nil else { return }
        lastChangeCount = NSPasteboard.general.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - capture

    private func tick() {
        let pb = NSPasteboard.general
        let cc = pb.changeCount
        guard cc != lastChangeCount else { return }
        lastChangeCount = cc
        guard Defaults[.clipboardCaptureEnabled] else { return }
        if cc == ignoreChangeCount { return }        // our own write-back (copy from history)
        guard let item = capture(from: pb) else { return }
        insert(item)
    }

    private func capture(from pb: NSPasteboard) -> ClipboardItem? {
        // files (Finder copy)
        if Defaults[.clipboardCaptureFiles],
           let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return ClipboardItem(kind: "files", files: urls.map { $0.path })
        }
        // image
        if Defaults[.clipboardCaptureImages],
           let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let id = UUID()
            let name = id.uuidString + ".png"
            try? fm.createDirectory(at: imageDir, withIntermediateDirectories: true)
            try? png.write(to: imageDir.appendingPathComponent(name))
            return ClipboardItem(id: id, kind: "image", imageFile: name)
        }
        // text
        if let s = pb.string(forType: .string),
           !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ClipboardItem(kind: "text", text: s)
        }
        return nil
    }

    private func insert(_ item: ClipboardItem) {
        var its = items
        switch item.kind {
        case "text": its.removeAll { $0.kind == "text" && $0.text == item.text }
        case "files": its.removeAll { $0.kind == "files" && $0.files == item.files }
        default: break
        }
        its.insert(item, at: 0)
        if its.count > maxItems {
            var excess = its.count - maxItems
            var i = its.count - 1
            while excess > 0 && i >= 0 {
                if !its[i].pinned {
                    removeImageFile(its[i])
                    its.remove(at: i)
                    excess -= 1
                }
                i -= 1
            }
        }
        items = its
        save()
    }

    // MARK: - actions

    /// 把历史条目写回系统剪贴板（并移到列表顶部）；不会再次被捕获
    func copy(_ item: ClipboardItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch item.kind {
        case "text":
            if let t = item.text { pb.setString(t, forType: .string) }
        case "files":
            if let f = item.files { pb.writeObjects(f.map { NSURL(fileURLWithPath: $0) }) }
        case "image":
            if let img = image(for: item) { pb.writeObjects([img]) }
        default:
            break
        }
        ignoreChangeCount = pb.changeCount
        lastChangeCount = pb.changeCount
        if let idx = items.firstIndex(where: { $0.id == item.id }), idx > 0 {
            var its = items
            let it = its.remove(at: idx)
            its.insert(it, at: 0)
            items = its
            save()
        }
    }

    func image(for item: ClipboardItem) -> NSImage? {
        guard let name = item.imageFile else { return nil }
        return NSImage(contentsOf: imageDir.appendingPathComponent(name))
    }

    func delete(_ item: ClipboardItem) {
        items.removeAll { $0.id == item.id }
        removeImageFile(item)
        save()
    }

    /// 置顶 / 取消置顶
    func togglePin(_ item: ClipboardItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].pinned.toggle()
        save()
    }

    /// 清空（保留置顶项）
    func clearAll() {
        for it in items where !it.pinned { removeImageFile(it) }
        items = items.filter { $0.pinned }
        save()
    }

    private func removeImageFile(_ item: ClipboardItem) {
        guard let name = item.imageFile else { return }
        try? fm.removeItem(at: imageDir.appendingPathComponent(name))
    }

    // MARK: - persistence

    private func load() {
        guard let data = try? Data(contentsOf: storeURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let list = try? dec.decode([ClipboardItem].self, from: data) {
            items = list
        }
    }

    private func save() {
        try? fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(items) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }
}
