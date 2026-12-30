//
//  LyricsExtras.swift
//  eavesparrow
//
//  Lyrics P1 增补：显示助手（繁简转换 / 行过滤 / 当前行）、菜单栏歌词、歌词列表窗。
//

import AppKit
import Combine
import Defaults
import Foundation
import LyricsCore
import LyricsService
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 显示助手

enum LyricsDisplay {
    /// 繁简转换（按设置 lyricsChineseConvert）
    static func convert(_ s: String) -> String {
        guard !s.isEmpty else { return s }
        switch Defaults[.lyricsChineseConvert] {
        case "simplified":
            return s.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? s
        case "traditional":
            return s.applyingTransform(StringTransform("Simplified-Traditional"), reverse: false) ?? s
        default:
            return s
        }
    }

    struct FilterRule {
        let text: String
        let regex: NSRegularExpression?
    }

    /// 解析 lyricsFilterRules：每行一条；以 "/" 开头 = 正则
    static func filterRules() -> [FilterRule] {
        Defaults[.lyricsFilterRules]
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { raw in
                if raw.hasPrefix("/"), raw.count > 1 {
                    let pat = String(raw.dropFirst())
                    return FilterRule(text: pat, regex: try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]))
                }
                return FilterRule(text: raw, regex: nil)
            }
    }

    /// 应用歌词行过滤（开启时）
    static func filteredLines(_ lyrics: Lyrics) -> [LyricsLine] {
        let lines = lyrics.lines
        guard Defaults[.lyricsFilterEnabled] else { return lines }
        let rules = filterRules()
        guard !rules.isEmpty else { return lines }
        return lines.filter { line in
            let content = line.content
            for r in rules {
                if let re = r.regex {
                    if re.firstMatch(in: content, range: NSRange(content.startIndex..., in: content)) != nil { return false }
                } else if content.range(of: r.text, options: [.caseInsensitive]) != nil {
                    return false
                }
            }
            return true
        }
    }

    static func currentIndex(_ lines: [LyricsLine], elapsed: Double) -> Int {
        guard !lines.isEmpty else { return 0 }
        var lo = 0, hi = lines.count - 1, ans = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].position <= elapsed {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    static func elapsed(now: Date, musicManager: MusicManager) -> Double {
        guard musicManager.isPlaying else { return musicManager.elapsedTime }
        let delta = now.timeIntervalSince(musicManager.timestampDate)
        let progressed = musicManager.elapsedTime + delta * musicManager.playbackRate
        return min(max(progressed, 0), max(musicManager.songDuration, 0))
    }

    /// 当前行唱歌进度 0…1：有逐字时间标签时逐字推进，否则整行线性填充（到下一行为止）
    static func progress(_ line: LyricsLine, elapsed: Double, next: LyricsLine?, songDuration: Double) -> Double {
        let rel = elapsed - line.position
        let n = Double(max(line.content.count, 1))
        if let timetag = line.attachments.timetag, !timetag.tags.isEmpty {
            let tags = timetag.tags.sorted { $0.time < $1.time }
            if rel <= tags[0].time { return 0 }
            var frac = Double(tags[0].index) / n
            for i in 0..<tags.count where tags[i].time <= rel {
                let cur = tags[i]
                let fracCur = Double(cur.index) / n
                if i + 1 < tags.count {
                    let nxt = tags[i + 1]
                    let span = max(nxt.time - cur.time, 0.001)
                    let t = min(max((rel - cur.time) / span, 0), 1)
                    frac = fracCur + Double(nxt.index - cur.index) / n * t
                } else {
                    frac = fracCur
                }
            }
            return min(max(frac, 0), 1)
        }

        let dur: Double
        if let d = line.attachments.timetag?.duration, d > 0 {
            dur = d
        } else if let next, next.position > line.position {
            dur = next.position - line.position
        } else {
            dur = max(2.0, songDuration - line.position)
        }
        return min(max(rel / dur, 0), 1)
    }

    /// 菜单栏 / 合并标签用：当前行文本（已转换，截断到 maxLength）
    @MainActor
    static func currentLineText(maxLength: Int = 18) -> String? {
        guard let lyrics = LyricsManager.shared.lyrics else { return nil }
        let lines = filteredLines(lyrics)
        guard !lines.isEmpty else { return nil }
        let elapsed = elapsed(now: Date(), musicManager: MusicManager.shared)
            + Double(Defaults[.lyricsOffsetMs]) / 1000.0
        let idx = currentIndex(lines, elapsed: elapsed)
        let text = convert(lines[idx].content).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.count > maxLength { return String(text.prefix(maxLength)) + "…" }
        return text
    }

    static func adjustOffset(by ms: Int) {
        Defaults[.lyricsOffsetMs] = min(max(Defaults[.lyricsOffsetMs] + ms, -5000), 5000)
    }
}

/// 打开 设置 → 歌词 页
@MainActor
func openLyricsSettings() {
    SettingsView.pendingTab = "Lyrics"
    SettingsWindowController.shared.showWindow()
    NotificationCenter.default.post(name: SettingsView.switchTabNotification, object: "Lyrics")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
        NotificationCenter.default.post(name: SettingsView.switchTabNotification, object: "Lyrics")
    }
}

// MARK: - 菜单栏歌词（独立 status item；合并模式下不显示）

@MainActor
final class MenuBarLyricsController: NSObject, NSMenuDelegate {
    static let shared = MenuBarLyricsController()

    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    private override init() { super.init() }

    func start() {
        guard !started else { return }
        started = true
        Defaults.publisher(.lyricsMenuBarEnabled).sink { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }.store(in: &cancellables)
        Defaults.publisher(.lyricsMenuBarMergeWithIcon).sink { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }.store(in: &cancellables)
        refresh()
    }

    private func refresh() {
        let show = Defaults[.lyricsMenuBarEnabled] && !Defaults[.lyricsMenuBarMergeWithIcon]
        if show {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.button?.font = .systemFont(ofSize: 12)
                let menu = NSMenu()
                menu.delegate = self
                item.menu = menu
                statusItem = item
            }
            if timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updateTitle() }
                }
            }
            updateTitle()
        } else {
            timer?.invalidate()
            timer = nil
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
        }
    }

    private func updateTitle() {
        guard let button = statusItem?.button else { return }
        button.title = LyricsDisplay.currentLineText(maxLength: 18) ?? "♪"
    }

    // MARK: 菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ sel: Selector, state: Bool = false) {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            item.target = self
            item.state = state ? .on : .off
            menu.addItem(item)
        }
        add("歌词列表…", #selector(actOpenList))
        add("显示桌面歌词", #selector(actToggleDesktop), state: Defaults[.lyricsDesktopEnabled])
        menu.addItem(.separator())
        add("歌词偏移 +100 ms", #selector(actOffsetUp))
        add("歌词偏移 −100 ms", #selector(actOffsetDown))
        add("当前偏移：\(Defaults[.lyricsOffsetMs]) ms（点击重置）", #selector(actOffsetReset))
        menu.addItem(.separator())
        add("标记为错误的歌词", #selector(actMarkWrong))
        add("搜索歌词…", #selector(actSearch))
        menu.addItem(.separator())
        add("关闭菜单栏歌词", #selector(actCloseMenuBar))
    }

    @objc private func actOpenList() { LyricsListWindowController.shared.show() }
    @objc private func actToggleDesktop() { Defaults[.lyricsDesktopEnabled].toggle() }
    @objc private func actOffsetUp() { LyricsDisplay.adjustOffset(by: 100) }
    @objc private func actOffsetDown() { LyricsDisplay.adjustOffset(by: -100) }
    @objc private func actOffsetReset() { Defaults[.lyricsOffsetMs] = 0 }
    @objc private func actMarkWrong() { LyricsManager.shared.markCurrentWrong() }
    @objc private func actSearch() { LyricsSearchWindowController.shared.show() }
    @objc private func actCloseMenuBar() { Defaults[.lyricsMenuBarEnabled] = false }
}

// MARK: - 歌词窗口（对标原版：圆角半透明浮窗 + 多行歌词上下滚动 + 当前行高亮）

/// 无边框歌词窗口：要能成为 key window，否则窗口里的 SwiftUI 菜单弹层拿不到 key 状态
final class KeyableBorderlessWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LyricsListWindowController: NSWindowController, NSWindowDelegate {
    static let shared = LyricsListWindowController()

    private init() {
        let w = KeyableBorderlessWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 400),
                                        styleMask: [.borderless, .resizable],
                                        backing: .buffered, defer: false)
        w.title = L.t("歌词", "Lyrics")
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.isMovableByWindowBackground = true
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.minSize = NSSize(width: 340, height: 260)
        w.center()
        super.init(window: w)
        let host = NSHostingView(rootView: LyricsListView())
        host.layer?.cornerRadius = 18
        host.layer?.masksToBounds = true
        w.contentView = host
        w.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible != true { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }
}

struct LyricsListView: View {
    @ObservedObject private var musicManager = MusicManager.shared
    @ObservedObject private var lyricsManager = LyricsManager.shared
    @Default(.lyricsOffsetMs) private var offsetMs
    @Default(.lyricsChineseConvert) private var chineseConvert
    @Default(.lyricsFilterEnabled) private var filterEnabled
    @Default(.lyricsFilterRules) private var filterRules
    @State private var currentLineID = -1
    @State private var linesCache: [LyricsLine] = []
    @State private var linesCacheKey: String = ""
    private let timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    /// 缓存：filteredLines 只在 歌词 / 过滤设置 变化时重算（原先每次 body 重算，0.25s 一次）
    private var lines: [LyricsLine] { linesCache }

    private var currentLinesKey: String {
        let ly = lyricsManager.lyrics
        return "\(ly?.lines.count ?? -1)|\(ly?.idTags[.title] ?? "")|\(ly?.idTags[.artist] ?? "")|\(filterEnabled)|\(filterRules)|\(chineseConvert)"
    }

    private func refreshLinesCache() {
        let k = currentLinesKey
        guard k != linesCacheKey else { return }
        linesCacheKey = k
        linesCache = lyricsManager.lyrics.map { LyricsDisplay.filteredLines($0) } ?? []
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color(white: 0.32).opacity(0.94)
            if lines.isEmpty {
                VStack(spacing: 10) {
                    Text(lyricsManager.isLoading ? "…" : L.t("暂无歌词", "No lyrics"))
                        .foregroundStyle(Color.white.opacity(0.6))
                    Button(L.t("搜索歌词…", "Search lyrics…")) { LyricsSearchWindowController.shared.show() }
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                lyricsScroll
            }
            topBar
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .frame(minWidth: 340, minHeight: 260)
        .contextMenu { menuItems }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in _ = LyricsManager.shared.importLRC(from: url) }
            }
            return true
        }
        .onAppear { refreshLinesCache() }
    }

    private var lyricsScroll: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 8) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                        row(idx: idx, line: line).id(idx)
                    }
                }
                .padding(.vertical, 150)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity)
            }
            .onReceive(timer) { now in
                refreshLinesCache()
                let all = lines
                guard !all.isEmpty else { return }
                let elapsed = LyricsDisplay.elapsed(now: now, musicManager: musicManager)
                    + Double(offsetMs) / 1000.0
                let idx = LyricsDisplay.currentIndex(all, elapsed: elapsed)
                if idx != currentLineID {
                    currentLineID = idx
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(idx, anchor: .center)
                    }
                }
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                LyricsListWindowController.shared.window?.close()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L.t("关闭", "Close"))
            Spacer()
            Menu { menuItems } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L.t("更多…", "More…"))
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    @ViewBuilder
    private var menuItems: some View {
        Button(L.t("搜索歌词…", "Search lyrics…")) { LyricsSearchWindowController.shared.show() }
        Button(L.t("导入 .lrc…", "Import .lrc…")) { importPanel() }
        Divider()
        Button(L.t("标记当前歌词为错误", "Mark current lyrics wrong")) {
            lyricsManager.markCurrentWrong()
        }
        .disabled(lyricsManager.lyrics == nil)
        Button(L.t("歌词设置…", "Lyrics settings…")) { openLyricsSettings() }
    }

    private func importPanel() {
        let panel = NSOpenPanel()
        var types: [UTType] = []
        if let a = UTType(filenameExtension: "lrc") { types.append(a) }
        if let b = UTType(filenameExtension: "lrcx") { types.append(b) }
        if !types.isEmpty { panel.allowedContentTypes = types }
        panel.allowsMultipleSelection = false
        panel.prompt = L.t("导入", "Import")
        if panel.runModal() == .OK, let url = panel.url {
            _ = LyricsManager.shared.importLRC(from: url)
        }
    }

    private func row(idx: Int, line: LyricsLine) -> some View {
        let isCurrent = idx == currentLineID
        let dist = isCurrent ? 0 : abs(idx - currentLineID)
        let tr = line.attachments.translation() ?? ""
        return VStack(spacing: 2) {
            if isCurrent {
                // 正在唱的当前行：整行发光（不做卡拉OK进度填充）
                ZStack {
                    Text(LyricsDisplay.convert(line.content))
                        .foregroundStyle(Color(red: 0.78, green: 0.89, blue: 0.48).opacity(0.75))
                        .blur(radius: 10)
                    Text(LyricsDisplay.convert(line.content))
                        .foregroundStyle(Color(red: 0.78, green: 0.89, blue: 0.48))
                }
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
            } else {
                Text(LyricsDisplay.convert(line.content))
                    .font(.system(size: dist <= 1 ? 17 : 15, weight: .regular))
                    .foregroundStyle(Color.white.opacity(dimFor(dist)))
            }
            if !tr.isEmpty {
                Text(LyricsDisplay.convert(tr))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(dimFor(dist) * 0.7))
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            let target = max(0, line.position - Double(offsetMs) / 1000.0)
            musicManager.seek(to: target)
        }
    }

    private func dimFor(_ dist: Int) -> Double {
        switch dist {
        case 0: return 1
        case 1: return 0.78
        case 2: return 0.55
        case 3: return 0.38
        default: return 0.26
        }
    }
}

// MARK: - 菜单栏图标标签（合并模式下把当前歌词拼在图标旁）

/// 合并模式下的歌词文本模型：Timer 只在行变化时 publish（避免 TimelineView 在 MenuBarExtra label 里造成布局风暴）
@MainActor
final class MenuBarLyricsModel: ObservableObject {
    static let shared = MenuBarLyricsModel()
    @Published var text: String = "♪"
    private var timer: Timer?
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    private func refresh() {
        let merged = Defaults[.lyricsMenuBarEnabled] && Defaults[.lyricsMenuBarMergeWithIcon]
        let new = merged ? (LyricsDisplay.currentLineText(maxLength: 16) ?? "♪") : ""
        if new != text { text = new }
    }
}

struct MenuBarIconLabel: View {
    @ObservedObject private var model = MenuBarLyricsModel.shared
    @Default(.lyricsMenuBarEnabled) private var enabled
    @Default(.lyricsMenuBarMergeWithIcon) private var merge

    var body: some View {
        if enabled && merge {
            HStack(spacing: 4) {
                Image(systemName: "sparkle")
                Text(model.text.isEmpty ? "♪" : model.text)
            }
        } else {
            Image(systemName: "sparkle")
        }
    }
}

// MARK: - 日文注音（inline 注音文本：漢字(かんじ)）

extension LyricsDisplay {
    /// 把 line.attachments.furigana 渲染成「漢字(かんじ)」形式；没有注音返回 nil
    static func furiganaText(for line: LyricsLine) -> String? {
        guard let attr = line.attachments.furigana, !attr.attributes.isEmpty else { return nil }
        let chars = Array(line.content)
        var out = ""
        var pos = 0
        for a in attr.attributes.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            let lo = max(pos, min(a.range.lowerBound, chars.count))
            let hi = max(lo, min(a.range.upperBound, chars.count))
            if lo > pos { out += String(chars[pos..<lo]) }
            if hi > lo { out += String(chars[lo..<hi]) }
            out += "(\(a.content))"
            pos = hi
        }
        if pos < chars.count { out += String(chars[pos...]) }
        return out.isEmpty ? nil : out
    }
}

// MARK: - 酷我歌词源（Kit 没有 provider，自己写：搜索 + songinfoandlrc）

final class KuwoProvider: LyricsProvider {
    private struct Item {
        let id: String
        let duration: Double?
        let title: String
        let artist: String
    }

    func lyricsPublisher(request: LyricsSearchRequest) -> AnyPublisher<Lyrics, Never> {
        Future<Lyrics?, Never> { promise in
            Task {
                var searchTitle = ""
                if case let .info(t, _) = request.searchTerm {
                    searchTitle = t
                }
                let items = await Self.search(request.searchTerm.description, limit: max(request.limit, 8))
                #if DEBUG
                NSLog("[lyrics] kuwo: query=%@ items=%d", request.searchTerm.description, items.count)
                #endif
                let sorted = items.sorted {
                    abs(($0.duration ?? 999) - request.duration) < abs(($1.duration ?? 999) - request.duration)
                }
                // 歌名包含搜索词的优先（避开伴奏/串烧），再按时长接近度
                let titleHits = sorted.filter {
                    !searchTitle.isEmpty && $0.title.localizedCaseInsensitiveContains(searchTitle)
                }
                let ordered = titleHits + sorted.filter { it in !titleHits.contains { $0.id == it.id } }
                var found: Lyrics?
                for item in ordered.prefix(4) {
                    if let lrc = await Self.fetchLRC(id: item.id) {
                        lrc.idTags[.title] = item.title
                        lrc.idTags[.artist] = item.artist
                        lrc.metadata.request = request
                        found = lrc
                        #if DEBUG
                        NSLog("[lyrics] kuwo: fetched id=%@ lines=%d", item.id, lrc.lines.count)
                        #endif
                        break
                    }
                }
                #if DEBUG
                if found == nil { NSLog("[lyrics] kuwo: no lyrics found (tried %d)", min(ordered.count, 4)) }
                #endif
                promise(.success(found))
            }
        }
        .compactMap { $0 }
        .eraseToAnyPublisher()
    }

    private static func search(_ query: String, limit: Int) async -> [Item] {
        guard let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://search.kuwo.cn/r.s?all=\(q)&ft=music&itemset=web_2013&client=kt&pn=0&rn=\(limit)&rformat=json&encoding=utf8") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return [] }
        let text = String(data: data, encoding: .utf8) ?? ""
        // 酷我返回的是单引号 JSON
        let json = text.replacingOccurrences(of: "'", with: "\"")
        guard let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let list = obj["abslist"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let rid = item["MUSICRID"] as? String else { return nil }
            let id = rid.replacingOccurrences(of: "MUSIC_", with: "")
            var dur: Double?
            if let d = item["DURATION"] as? String { dur = Double(d) }
            else if let d = item["DURATION"] as? NSNumber { dur = d.doubleValue }
            func clean(_ s: Any?) -> String {
                ((s as? String) ?? "").replacingOccurrences(of: "&nbsp;", with: " ")
            }
            return Item(id: id, duration: dur,
                        title: clean(item["SONGNAME"]), artist: clean(item["ARTIST"]))
        }
    }

    private static func fetchLRC(id: String) async -> Lyrics? {
        guard let url = URL(string: "http://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=\(id)") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = obj["data"] as? [String: Any],
              let list = d["lrclist"] as? [[String: Any]], !list.isEmpty else { return nil }
        var lines: [String] = []
        for item in list {
            guard let t = Double((item["time"] as? String) ?? ""),
                  let s = item["lineLyric"] as? String else { continue }
            let m = Int(t) / 60
            let sec = t - Double(m * 60)
            lines.append(String(format: "[%02d:%05.2f]%@", m, sec, s))
        }
        guard !lines.isEmpty, let lrc = Lyrics(lines.joined(separator: "\n")) else { return nil }
        return lrc
    }
}

// MARK: - Touch Bar 歌词

@MainActor
final class TouchBarLyricsController: NSObject, NSTouchBarDelegate {
    static let shared = TouchBarLyricsController()

    private var bar: NSTouchBar?
    private var label: NSTextField?
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()

    private override init() { super.init() }

    func start() {
        Defaults.publisher(.lyricsTouchBarEnabled).sink { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }.store(in: &cancellables)
        refresh()
    }

    private func refresh() {
        if Defaults[.lyricsTouchBarEnabled] {
            if bar == nil {
                let b = NSTouchBar()
                b.delegate = self
                b.defaultItemIdentifiers = [.eavesSparrowLyricsLine]
                NSApp.touchBar = b
                bar = b
            }
            if timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tick() }
                }
            }
            tick()
        } else {
            timer?.invalidate()
            timer = nil
            NSApp.touchBar = nil
            bar = nil
            label = nil
        }
    }

    private func tick() {
        label?.stringValue = LyricsDisplay.currentLineText(maxLength: 30) ?? "♪"
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == .eavesSparrowLyricsLine else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        let l = NSTextField(labelWithString: "♪")
        l.font = .systemFont(ofSize: 16)
        l.lineBreakMode = .byTruncatingTail
        l.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true
        item.view = l
        label = l
        return item
    }
}

extension NSTouchBarItem.Identifier {
    static let eavesSparrowLyricsLine = NSTouchBarItem.Identifier("com.zliz.eavesparrow.lyrics.line")
}

// MARK: - 搜索歌词窗口（对标原版：歌曲/艺人 + 结果表（歌曲·艺人·来源）+ 封面）

@MainActor
final class LyricsSearchWindowController: NSWindowController, NSWindowDelegate {
    static let shared = LyricsSearchWindowController()

    private init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 420),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        EavesWindowChrome.style(w, title: L.t("搜索歌词", "Search Lyrics"))
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 560, height: 320)
        w.center()
        super.init(window: w)
        w.contentView = NSHostingView(rootView: LyricsSearchView())
        w.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        let wasVisible = window?.isVisible == true
        NSApp.activate(ignoringOtherApps: true)
        if !wasVisible { window?.center() }
        window?.makeKeyAndOrderFront(nil)
        if wasVisible {
            NotificationCenter.default.post(name: LyricsSearchView.refreshNotification, object: nil)
        }
    }
}

struct LyricsSearchView: View {
    /// 窗口已开着又点了一次「搜索歌词」→ 用当前歌刷新查询
    static let refreshNotification = Notification.Name("EavesSparrow.lyricsSearch.refresh")
    @ObservedObject private var musicManager = MusicManager.shared
    @ObservedObject private var lyricsManager = LyricsManager.shared
    @State private var queryTitle = ""
    @State private var queryArtist = ""
    @State private var selectedID: UUID?
    @State private var didAutoSearch = false

    private var results: [LyricsManager.Candidate] { lyricsManager.searchResults }

    var body: some View {
        ZStack {
            EavesWindowBackground()
            VStack(spacing: 0) {
                header
                searchBar
                Divider().overlay(EavesTheme.stroke)
                HStack(spacing: 0) {
                    resultList
                    Divider().overlay(EavesTheme.stroke)
                    artworkPanel
                }
            }
        }
        .frame(minWidth: 560, minHeight: 320)
        .preferredColorScheme(.dark)
        .onAppear { prefillAndSearch() }
        .onReceive(NotificationCenter.default.publisher(for: LyricsSearchView.refreshNotification)) { _ in
            prefillAndSearch(force: true)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor, Color.purple.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "music.note.list").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(L.t("搜索歌词", "Search Lyrics")).font(.system(size: 15, weight: .semibold)).foregroundStyle(EavesTheme.text)
                Text(L.t("在线匹配并应用到当前歌曲", "Match lyrics online and apply to the current song")).font(.system(size: 10.5)).foregroundStyle(EavesTheme.subtext)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 28)
        .padding(.bottom, 6)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Text(L.t("歌曲:", "Title:"))
                .foregroundStyle(EavesTheme.subtext)
            TextField(L.t("歌曲名", "Song title"), text: $queryTitle)
                .textFieldStyle(.roundedBorder)
                .onSubmit { runSearch() }
            Text(L.t("艺人:", "Artist:"))
                .foregroundStyle(EavesTheme.subtext)
            TextField(L.t("歌手", "Artist"), text: $queryArtist)
                .textFieldStyle(.roundedBorder)
                .onSubmit { runSearch() }
            Button(L.t("搜索", "Search")) { runSearch() }
                .buttonStyle(EavesPrimaryButtonStyle(compact: true))
                .disabled(lyricsManager.isSearchingCandidates)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var resultList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(L.t("歌曲", "Title")).frame(maxWidth: .infinity, alignment: .leading)
                Text(L.t("艺人", "Artist")).frame(width: 110, alignment: .leading)
                Text(L.t("来源", "Source")).frame(width: 76, alignment: .leading)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            if results.isEmpty {
                Spacer()
                if lyricsManager.isSearchingCandidates {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(L.t("搜索中…", "Searching…")).foregroundStyle(.secondary)
                    }
                } else {
                    Text(didAutoSearch && !queryTitle.isEmpty
                         ? L.t("没有找到匹配的歌词", "No lyrics found")
                         : L.t("输入歌曲名后点「搜索」", "Enter a title and press Search"))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(results) { c in
                            row(c)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Divider()
                HStack {
                    if lyricsManager.isSearchingCandidates {
                        ProgressView().controlSize(.small)
                        Text(L.t("搜索中…", "Searching…")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(L.t("共 \(results.count) 条 · 双击一条应用到当前歌曲",
                                 "\(results.count) results · double-click to apply"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ c: LyricsManager.Candidate) -> some View {
        let isSel = selectedID == c.id
        return HStack(spacing: 0) {
            Text(c.lyrics.idTags[.title] ?? "—")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(c.lyrics.idTags[.artist] ?? "—")
                .lineLimit(1)
                .frame(width: 110, alignment: .leading)
            Text(LyricsSearchView.sourceName(c.source))
                .lineLimit(1)
                .foregroundStyle(isSel ? Color.white.opacity(0.85) : Color.secondary)
                .frame(width: 76, alignment: .leading)
        }
        .font(.system(size: 13))
        .foregroundStyle(isSel ? Color.white : Color.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isSel ? Color.accentColor : Color.clear)
                .padding(.horizontal, 6)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { apply(c) }
        .onTapGesture { selectedID = c.id }
        .contextMenu {
            Button(L.t("应用到当前歌曲", "Apply to current song")) { apply(c) }
        }
    }

    private var artworkPanel: some View {
        Image(nsImage: musicManager.albumArt)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 230)
            .frame(maxHeight: .infinity)
            .clipped()
            .background(Color.secondary.opacity(0.06))
    }

    private func apply(_ c: LyricsManager.Candidate) {
        selectedID = c.id
        lyricsManager.apply(c)
        LyricsSearchWindowController.shared.window?.close()
    }

    static func sourceName(_ s: String) -> String {
        switch s {
        case "netease": return "163"
        case "qq": return "QQMusic"
        case "kugou": return "Kugou"
        case "kuwo": return "Kuwo"
        case "gecimi": return "Gecimi"
        case "syair": return "Syair"
        case "lrclib": return "lrclib"
        default: return s
        }
    }

    private func prefillAndSearch(force: Bool = false) {
        guard force || !didAutoSearch else { return }
        didAutoSearch = true
        let mm = MusicManager.shared
        let t = mm.songTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty && t != "I'm Handsome" && t != "Not Playing" && t != "Song" {
            queryTitle = t
            queryArtist = mm.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
            runSearch()
        } else if force {
            runSearch()
        }
    }

    private func runSearch() {
        let t = queryTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = queryArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        selectedID = nil
        let dur = MusicManager.shared.songDuration
        lyricsManager.searchCandidates(title: t, artist: a, duration: dur > 0 ? dur : 180)
    }
}
