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
    SettingsWindowController.shared.showWindow()
    NotificationCenter.default.post(name: SettingsView.switchTabNotification, object: "Lyrics")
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
                    Task { @MainActor in self?.updateTitle() }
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
    @objc private func actSearch() { openLyricsSettings() }
    @objc private func actCloseMenuBar() { Defaults[.lyricsMenuBarEnabled] = false }
}

// MARK: - 歌词列表窗口（多行滚动 + 当前行高亮 + 双击跳转）

@MainActor
final class LyricsListWindowController: NSWindowController, NSWindowDelegate {
    static let shared = LyricsListWindowController()

    private init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 560),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = L.t("歌词", "Lyrics")
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 300, height: 360)
        w.center()
        super.init(window: w)
        w.contentView = NSHostingView(rootView: LyricsListView())
        w.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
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
    private let timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    private var lines: [LyricsLine] {
        guard let lyrics = lyricsManager.lyrics else { return [] }
        return LyricsDisplay.filteredLines(lyrics)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if lines.isEmpty {
                Spacer()
                Text(lyricsManager.isLoading ? "…" : L.t("暂无歌词", "No lyrics"))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                                row(idx: idx, line: line).id(idx)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onReceive(timer) { now in
                        let all = lines
                        guard !all.isEmpty else { return }
                        let elapsed = LyricsDisplay.elapsed(now: now, musicManager: musicManager)
                            + Double(offsetMs) / 1000.0
                        let idx = LyricsDisplay.currentIndex(all, elapsed: elapsed)
                        if idx != currentLineID {
                            currentLineID = idx
                            withAnimation(.easeInOut(duration: 0.2)) {
                                proxy.scrollTo(idx, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .frame(minWidth: 300, minHeight: 360)
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in _ = LyricsManager.shared.importLRC(from: url) }
            }
            return true
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(musicManager.songTitle.isEmpty ? "—" : musicManager.songTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(musicManager.artistName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button(L.t("搜索歌词…", "Search…")) { openLyricsSettings() }
                .controlSize(.small)
            Button(L.t("导入 .lrc…", "Import .lrc…")) { importPanel() }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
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

    @ViewBuilder
    private func row(idx: Int, line: LyricsLine) -> some View {
        let isCurrent = idx == currentLineID
        let tr = line.attachments.translation() ?? ""
        VStack(alignment: .leading, spacing: 1) {
            Text(LyricsDisplay.convert(line.content))
                .font(.system(size: isCurrent ? 15 : 13, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
            if !tr.isEmpty {
                Text(LyricsDisplay.convert(tr))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isCurrent ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            let target = max(0, line.position - Double(offsetMs) / 1000.0)
            musicManager.seek(to: target)
        }
    }
}

// MARK: - 菜单栏图标标签（合并模式下把当前歌词拼在图标旁）

struct MenuBarIconLabel: View {
    @Default(.lyricsMenuBarEnabled) private var enabled
    @Default(.lyricsMenuBarMergeWithIcon) private var merge

    var body: some View {
        if enabled && merge {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                HStack(spacing: 4) {
                    Image(systemName: "sparkle")
                    Text(LyricsDisplay.currentLineText(maxLength: 16) ?? "♪")
                }
            }
        } else {
            Image(systemName: "sparkle")
        }
    }
}
