//
//  ClipboardMonitor.swift
//  eavesparrow
//
//  剪贴板历史（Maccy 风格增强版）：
//  - 捕获文本（同时保留 HTML/RTF 富文本）/ 图片（Vision OCR 标题）/ 文件
//  - 记录来源 App、复制次数、首次/最近时间；重复项继承置顶与 pin 键，不再丢置顶
//  - 忽略规则：内置隐私类型 + 通用剪贴板开关 + 忽略 App / 仅白名单 + 忽略正则 + 忽略下一次
//  - 捕获后的图片编码/OCR/持久化全部后台化，不卡主线程
//  - 存储：~/Library/Application Support/EavesSparrow/Clipboard/items.json（兼容旧数据）
//

import AppKit
import Combine
import Defaults
import ImageIO
import Vision
import ApplicationServices

struct ClipboardItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()
    var kind: String            // "text" | "image" | "files"
    var text: String? = nil
    var files: [String]? = nil
    var imageFile: String? = nil
    var pinned: Bool = false

    // v2（Maccy 风格）可选字段，旧 items.json 可无损解码
    var pinKey: String? = nil           // "1"..."9"（⌥数字 快速复制）
    var copies: Int? = nil              // 重复复制次数
    var lastUsed: Date? = nil           // 最近复制/写回时间
    var sourceApp: String? = nil        // 来源 App bundle id
    var ocrTitle: String? = nil         // 图片 OCR 文本（可搜索）
    var htmlData: Data? = nil           // 富文本载荷
    var rtfData: Data? = nil

    var copyCount: Int { copies ?? 1 }
    var lastActive: Date { lastUsed ?? date }
    var hasRichText: Bool { htmlData != nil || rtfData != nil }

    var snippet: String {
        switch kind {
        case "text":
            let t = (text ?? "").replacingOccurrences(of: "\n", with: " ⏎ ")
            return t.isEmpty ? L.t("（空文本）", "(empty text)") : t
        case "files":
            return (files ?? []).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        case "image":
            if let o = ocrTitle, !o.isEmpty { return o }
            return L.t("图片", "Image")
        default: return ""
        }
    }

    var searchBlob: String {
        var parts: [String] = [snippet]
        if let t = text { parts.append(t) }
        if let f = files { parts.append(f.joined(separator: " ")) }
        if let o = ocrTitle { parts.append(o) }
        return parts.joined(separator: "\n").lowercased()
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

    /// 显示顺序：置顶在前（按 pin 键 / 时间），其余按设置排序（默认最近活跃优先）
    var displayItems: [ClipboardItem] {
        let pinnedItems = items.filter { $0.pinned }.sorted { a, b in
            let ka = a.pinKey ?? "~"
            let kb = b.pinKey ?? "~"
            if ka != kb { return ka < kb }
            return a.lastActive > b.lastActive
        }
        let sortBy = Defaults[.clipboardSortBy]
        let unpinned = items.filter { !$0.pinned }.sorted { a, b in
            switch sortBy {
            case "firstCopiedAt": return a.date < b.date
            case "copies":
                if a.copyCount != b.copyCount { return a.copyCount > b.copyCount }
                return a.lastActive > b.lastActive
            default: return a.lastActive > b.lastActive
            }
        }
        return pinnedItems + unpinned
    }

    private var timer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var ignoreChangeCount = -1
    private var ignoreNextOnce = false

    private let fm = FileManager.default
    private var baseDir: URL {
        fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EavesSparrow/Clipboard", isDirectory: true)
    }
    private var storeURL: URL { baseDir.appendingPathComponent("items.json") }
    private var imageDir: URL { baseDir.appendingPathComponent("images", isDirectory: true) }

    // 后台队列：图片转码/OCR、持久化写盘、删除图片文件
    private let processQueue = DispatchQueue(label: "eavesparrow.clipboard.proc", qos: .userInitiated)
    private let ioQueue = DispatchQueue(label: "eavesparrow.clipboard.io", qos: .utility)

    // 缩略图 / 来源 App 图标缓存
    private let thumbCache = NSCache<NSString, NSImage>()
    private var appIconCache: [String: NSImage] = [:]

    private init() {
        thumbCache.countLimit = 80
        load()
    }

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

    /// 忽略下一次复制（设置里一键）
    func ignoreNextCopy() {
        ignoreNextOnce = true
    }

    // MARK: - capture

    private func tick() {
        let pb = NSPasteboard.general
        let cc = pb.changeCount
        guard cc != lastChangeCount else { return }
        lastChangeCount = cc
        guard Defaults[.clipboardCaptureEnabled] else { return }
        if cc == ignoreChangeCount { return }        // our own write-back (copy from history)
        if ignoreNextOnce { ignoreNextOnce = false; return }
        guard !Self.isIgnoredPasteboard(pb) else { return }

        let sourceApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if isIgnoredApp(sourceApp) { return }

        guard let snap = snapshot(from: pb, sourceApp: sourceApp) else { return }

        if snap.kind == "image" {
            let id = UUID()
            let name = id.uuidString + ".png"
            let imgDir = imageDir
            let tiff = snap.tiffData ?? Data()
            let srcApp = snap.sourceApp
            processQueue.async { [weak self] in
                guard let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else { return }
                try? FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
                try? png.write(to: imgDir.appendingPathComponent(name))
                let ocr = Self.recognizeText(fromImageData: png)
                let item = ClipboardItem(id: id, date: Date(), kind: "image", imageFile: name,
                                         copies: 1, lastUsed: Date(), sourceApp: srcApp, ocrTitle: ocr)
                DispatchQueue.main.async { self?.insert(item) }
            }
        } else {
            insert(snap.item(id: UUID()))
        }
    }

    private struct Snapshot {
        var kind: String
        var text: String? = nil
        var files: [String]? = nil
        var html: Data? = nil
        var rtf: Data? = nil
        var tiffData: Data? = nil
        var sourceApp: String? = nil

        func item(id: UUID) -> ClipboardItem {
            ClipboardItem(id: id, date: Date(), kind: kind, text: text, files: files,
                          copies: 1, lastUsed: Date(), sourceApp: sourceApp, htmlData: html, rtfData: rtf)
        }
    }

    private func snapshot(from pb: NSPasteboard, sourceApp: String?) -> Snapshot? {
        // files (Finder copy)
        if Defaults[.clipboardCaptureFiles],
           let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return Snapshot(kind: "files", files: urls.map { $0.path }, sourceApp: sourceApp)
        }
        // image
        if Defaults[.clipboardCaptureImages], let tiff = pb.data(forType: .tiff), !tiff.isEmpty {
            return Snapshot(kind: "image", tiffData: tiff, sourceApp: sourceApp)
        }
        // text (+ rich payloads)
        guard let s = pb.string(forType: .string),
              !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if isIgnoredText(s) { return nil }
        var html = pb.data(forType: .html)
        var rtf = pb.data(forType: .rtf)
        if let h = html, h.count > 1_500_000 { html = nil }
        if let r = rtf, r.count > 1_500_000 { rtf = nil }
        return Snapshot(kind: "text", text: s, html: html, rtf: rtf, sourceApp: sourceApp)
    }

    /// 密码管理器 / 隐私复制会打这些 pasteboard 类型 → 不收录
    private static let privatePasteboardTypes: [String] = [
        "org.nspasteboard.concealedtype",
        "org.nspasteboard.transienttype",
        "org.nspasteboard.autogeneratedtype",
    ]
    private static let privateVendors: [String] = [
        "com.agilebits.onepassword",
        "com.bitwarden.",
        "com.lastpass.",
        "com.apple.passwordsservice",
    ]

    private static func isIgnoredPasteboard(_ pb: NSPasteboard) -> Bool {
        let types = (pb.types ?? []).map { $0.rawValue.lowercased() }
        if Defaults[.clipboardIgnoreUniversal], types.contains("com.apple.is-remote-clipboard") { return true }
        for t in types {
            if privatePasteboardTypes.contains(t) { return true }
            if privateVendors.contains(where: { t.hasPrefix($0) }) { return true }
        }
        return false
    }

    private func isIgnoredApp(_ bundleID: String?) -> Bool {
        let list = Defaults[.clipboardIgnoredApps].map { $0.lowercased() }
        let id = (bundleID ?? "").lowercased()
        if Defaults[.clipboardOnlyListedApps] { return !list.contains(id) }
        return !id.isEmpty && list.contains(id)
    }

    private func isIgnoredText(_ s: String) -> Bool {
        for pat in Defaults[.clipboardIgnoreRegexps] where !pat.isEmpty {
            if let re = try? NSRegularExpression(pattern: pat),
               re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { return true }
        }
        return false
    }

    /// Vision OCR：图片条目生成可搜索标题（后台线程调用）
    private static func recognizeText(fromImageData data: Data) -> String? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.recognitionLanguages = ["zh-Hans", "en-US"]
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([req])
        let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let s = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        return String(s.prefix(200))
    }

    private func insert(_ item: ClipboardItem) {
        var newItem = item
        var its = items
        let now = Date()
        newItem.lastUsed = now
        if newItem.copies == nil { newItem.copies = 1 }

        // 去重：同内容视为重复；继承旧条目的 置顶 / pin 键 / 首次时间 / 复制次数
        var old: ClipboardItem?
        switch item.kind {
        case "text":
            old = its.first { $0.kind == "text" && $0.text == item.text }
        case "files":
            old = its.first { $0.kind == "files" && $0.files == item.files }
        default:
            break
        }
        if let old = old {
            newItem.pinned = old.pinned
            newItem.pinKey = old.pinKey
            newItem.date = old.date
            newItem.copies = old.copyCount + 1
            newItem.sourceApp = old.sourceApp ?? newItem.sourceApp
            newItem.ocrTitle = old.ocrTitle
            its.removeAll { $0.id == old.id }
        }

        its.insert(newItem, at: 0)
        trim(&its)
        items = its
        scheduleSave()
    }

    // MARK: - actions

    /// 把历史条目写回系统剪贴板（并移到最近使用）；不会再次被捕获。
    /// plainTextOnly = true → 无格式粘贴（只写 string，丢弃 HTML/RTF）。
    func copy(_ item: ClipboardItem, plainTextOnly: Bool = false) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch item.kind {
        case "text":
            if !plainTextOnly {
                if let rtf = item.rtfData { pb.setData(rtf, forType: .rtf) }
                if let html = item.htmlData { pb.setData(html, forType: .html) }
            }
            if let t = item.text { pb.setString(t, forType: .string) }
        case "files":
            if let f = item.files { pb.writeObjects(f.map { NSURL(fileURLWithPath: $0) }) }
        case "image":
            if let img = fullImage(for: item) { pb.writeObjects([img]) }
        default:
            break
        }
        ignoreChangeCount = pb.changeCount
        lastChangeCount = pb.changeCount
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            var its = items
            var it = its.remove(at: idx)
            it.lastUsed = Date()
            its.insert(it, at: 0)
            items = its
            scheduleSave()
        }
    }

    /// 行内缩略图（降采样 + NSCache 缓存，避免每次渲染读全图）
    func image(for item: ClipboardItem) -> NSImage? {
        guard let name = item.imageFile else { return nil }
        let key = name as NSString
        if let c = thumbCache.object(forKey: key) { return c }
        let url = imageDir.appendingPathComponent(name)
        guard let img = Self.downsample(url: url, maxPixel: 128) else { return nil }
        thumbCache.setObject(img, forKey: key, cost: 1)
        return img
    }

    /// 预览用原图
    func fullImage(for item: ClipboardItem) -> NSImage? {
        guard let name = item.imageFile else { return nil }
        return NSImage(contentsOf: imageDir.appendingPathComponent(name))
    }

    private static func downsample(url: URL, maxPixel: CGFloat) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// 来源 App 图标（14px）
    func sourceAppIcon(for item: ClipboardItem) -> NSImage? {
        guard let bid = item.sourceApp, !bid.isEmpty else { return nil }
        if let c = appIconCache[bid] { return c }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 14, height: 14)
        appIconCache[bid] = icon
        return icon
    }

    func delete(_ item: ClipboardItem) {
        items.removeAll { $0.id == item.id }
        removeImageFileAsync(item)
        scheduleSave()
    }

    /// 置顶 / 取消置顶（置顶时自动分配 ⌥1…⌥9 快捷键）
    func togglePin(_ item: ClipboardItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        if items[idx].pinned {
            items[idx].pinned = false
            items[idx].pinKey = nil
        } else {
            let used = Set(items.filter { $0.pinned }.compactMap { $0.pinKey })
            items[idx].pinned = true
            items[idx].pinKey = (1...9).map { String($0) }.first { !used.contains($0) }
        }
        scheduleSave()
    }

    func pinnedItem(forKey key: String) -> ClipboardItem? {
        displayItems.first { $0.pinned && $0.pinKey == key }
    }

    /// 上限被设置调小时立即裁剪（保留置顶项）
    func pruneToLimit() {
        var its = items
        let before = its.count
        trim(&its)
        if its.count != before {
            items = its
            scheduleSave()
        }
    }

    /// 超出上限时从最旧的非置顶项开始删
    private func trim(_ its: inout [ClipboardItem]) {
        let limit = maxItems
        guard its.count > limit else { return }
        var excess = its.count - limit
        var i = its.count - 1
        while excess > 0 && i >= 0 {
            if !its[i].pinned {
                removeImageFileAsync(its[i])
                its.remove(at: i)
                excess -= 1
            }
            i -= 1
        }
    }

    /// 清空（保留置顶项）
    func clearAll() {
        for it in items where !it.pinned { removeImageFileAsync(it) }
        items = items.filter { $0.pinned }
        scheduleSave()
    }

    /// 全部清空（含置顶项）
    func clearAllIncludingPinned() {
        for it in items { removeImageFileAsync(it) }
        items = []
        scheduleSave()
    }

    private func removeImageFileAsync(_ item: ClipboardItem) {
        guard let name = item.imageFile else { return }
        let dir = imageDir
        ioQueue.async {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    // MARK: - persistence（后台写 + 去抖，避免主线程卡顿）

    private var saveWork: DispatchWorkItem?

    private func scheduleSave() {
        let snapshot = items
        let url = storeURL
        let dir = baseDir
        saveWork?.cancel()
        let work = DispatchWorkItem {
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            guard let data = try? enc.encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        saveWork = work
        ioQueue.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let list = try? dec.decode([ClipboardItem].self, from: data) {
            items = list
        }
    }
}

/// 注入 ⌘V 自动粘贴（依赖主 App 的辅助功能权限）
enum ClipboardPaster {
    static func paste() {
        guard AXIsProcessTrusted() else { return }
        guard let src = CGEventSource(stateID: .combinedSessionState) else { return }
        src.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval)
        let vCode: CGKeyCode = 9   // QWERTY "V"
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: vCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: vCode, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    @discardableResult
    static func promptAccessibilityIfNeeded() -> Bool {
        if AXIsProcessTrusted() { return true }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        return false
    }
}
