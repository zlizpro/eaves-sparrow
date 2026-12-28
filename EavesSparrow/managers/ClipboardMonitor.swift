//
//  ClipboardMonitor.swift
//  eavesparrow
//
//  M3: 剪贴板逻辑已移入特性插件 feature-clipboard（MacPluginKit，dylib）。
//  本文件 = 宿主侧门面（API 与抽取前一致）：items 经 FeatureRuntime 定时拉取；图片/图标显示留在宿主。
//

import AppKit
import Combine
import Defaults
import ImageIO
import ApplicationServices

struct ClipboardItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()
    var kind: String            // "text" | "image" | "files"
    var text: String? = nil
    var files: [String]? = nil
    var imageFile: String? = nil
    var pinned: Bool = false

    var pinKey: String? = nil
    var copies: Int? = nil
    var lastUsed: Date? = nil
    var sourceApp: String? = nil
    var ocrTitle: String? = nil
    var htmlData: Data? = nil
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
    var storageFolderURL: URL { FeatureRuntime.shared.dataDir(for: .featureClipboard) }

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

    private var refreshTimer: Timer?
    private let thumbCache = NSCache<NSString, NSImage>()
    private var appIconCache: [String: NSImage] = [:]
    private let fm = FileManager.default

    private var imageDir: URL { storageFolderURL.appendingPathComponent("images", isDirectory: true) }

    private init() {
        thumbCache.countLimit = 80
        reload()
    }

    // MARK: - plugin bridge

    private var reloadInFlight = false

    func reload() {
        // 插件 load 放后台线程；每 0.8s 轮询 + 结果相等就不 @Published（避免无谓重渲染）
        guard !reloadInFlight else { return }
        reloadInFlight = true
        Task.detached(priority: .utility) { [weak self] in
            let res = FeatureRuntime.shared.call(.featureClipboard, ["op": "load"])
            var parsed: [ClipboardItem]?
            if let arr = res?["items"] as? [[String: Any]],
               let data = try? JSONSerialization.data(withJSONObject: arr) {
                let dec = JSONDecoder()
                dec.dateDecodingStrategy = .iso8601
                parsed = try? dec.decode([ClipboardItem].self, from: data)
            }
            await MainActor.run {
                guard let self else { return }
                self.reloadInFlight = false
                if res == nil {
                    // 插件不可用（未装 / 已卸载）→ 清空列表
                    if !self.items.isEmpty { self.items = [] }
                    return
                }
                if let parsed, parsed != self.items { self.items = parsed }
            }
        }
    }

    func start() {
        FeatureRuntime.shared.syncConfig(.featureClipboard)
        _ = FeatureRuntime.shared.call(.featureClipboard, ["op": "start"])
        reload()
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.reload()
        }
    }

    func stop() {
        _ = FeatureRuntime.shared.call(.featureClipboard, ["op": "stop"])
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    /// 忽略下一次复制（设置里一键）
    func ignoreNextCopy() {
        _ = FeatureRuntime.shared.call(.featureClipboard, ["op": "ignore_next"])
    }

    // MARK: - actions

    /// 把历史条目写回系统剪贴板（并移到最近使用）；不会再次被捕获。
    func copy(_ item: ClipboardItem, plainTextOnly: Bool = false) {
        _ = FeatureRuntime.shared.call(.featureClipboard, [
            "op": "copy", "id": item.id.uuidString, "plainTextOnly": plainTextOnly,
        ])
        reload()
    }

    /// 行内缩略图（降采样 + NSCache 缓存）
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
        _ = FeatureRuntime.shared.call(.featureClipboard, ["op": "delete", "id": item.id.uuidString])
        reload()
    }

    /// 置顶 / 取消置顶（置顶时自动分配 ⌥1…⌥9 快捷键）
    func togglePin(_ item: ClipboardItem) {
        _ = FeatureRuntime.shared.call(.featureClipboard, ["op": "toggle_pin", "id": item.id.uuidString])
        reload()
    }

    func pinnedItem(forKey key: String) -> ClipboardItem? {
        displayItems.first { $0.pinned && $0.pinKey == key }
    }

    /// 上限被设置调小时立即裁剪（保留置顶项）
    func pruneToLimit() {
        FeatureRuntime.shared.syncConfig(.featureClipboard)
        _ = FeatureRuntime.shared.call(.featureClipboard, ["op": "prune"])
        reload()
    }

    /// 清空（保留置顶项）
    func clearAll() {
        _ = FeatureRuntime.shared.call(.featureClipboard, ["op": "clear_all"])
        reload()
    }

    /// 全部清空（含置顶项）
    func clearAllIncludingPinned() {
        _ = FeatureRuntime.shared.call(.featureClipboard, ["op": "clear_all", "includingPinned": true])
        reload()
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
