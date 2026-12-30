//
//  LiveWindow.swift
//  eavesparrow
//
//  「电视直播」窗口（live 插件的界面）：自动发现/验证后的频道列表按分组 + 搜索展示，
//  点频道用现有播放器播放；支持右键换备用线路；「直播源…」管理内置源和自定义源。
//

import SwiftUI
import AppKit

@MainActor
final class LiveWindowController: ObservableObject {
    static let shared = LiveWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            EavesWindowChrome.style(w, title: L.t("电视直播管理", "Live TV Manager"))
            w.isReleasedWhenClosed = false
            w.center()
            w.minSize = NSSize(width: 580, height: 420)
            w.contentView = NSHostingView(rootView: LiveWindowView())
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let live = LiveService.shared
        live.loadChannels()
        Log.shared.info("live: window open channels=\(live.channels.count) updating=\(live.updating)")
        if live.channels.isEmpty && !live.updating && live.cliAvailable {
            live.runUpdate()
        }
    }

    func close() {
        window?.orderOut(nil)
    }
}

struct LiveWindowView: View {
    @ObservedObject private var live = LiveService.shared
    @ObservedObject private var model = AppModel.shared
    @State private var group = "全部"
    @State private var query = ""
    @State private var showSources = false

    private var filtered: [LiveChannel] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return live.channels.filter { ch in
            (group == "全部" || ch.group == group) &&
            (q.isEmpty || ch.name.localizedCaseInsensitiveContains(q))
        }
    }

    var body: some View {
        ZStack {
            EavesWindowBackground()
            VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "tv.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.accentColor)
                Text(L.t("电视直播管理", "Live TV Manager")).font(.system(size: 16, weight: .semibold)).foregroundStyle(EavesTheme.text)
                if live.updating || live.discovering {
                    ProgressView().controlSize(.small)
                    Text(live.discovering ? live.discoverText : live.progressText)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if let d = live.updatedAt {
                    Text(L.t("上次更新 \(Self.timeText(d)) · \(live.channels.count) 个频道",
                             "Updated \(Self.timeText(d)) · \(live.channels.count) channels"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L.t("订阅管理…", "Subscriptions…")) { showSources = true }
                    .help(L.t("直播源订阅：内置源开关、自定义源增删、自动更新", "Manage live source subscriptions"))
                Button(L.t("源文件", "Sources file")) { NSWorkspace.shared.open(live.sourcesURL) }
                    .help(L.t("用文本编辑器打开 sources.json 编辑订阅源", "Open sources.json in a text editor"))
                Button(L.t("数据目录", "Data folder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([live.channelsURL])
                }
                Button(L.t("更新直播源", "Update sources")) { live.runUpdate() }
                    .disabled(live.updating || live.discovering || !live.cliAvailable)
            }
            if let notice = live.resultNotice {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            }
            HStack(spacing: 10) {
                Picker("", selection: $group) {
                    Text(L.t("全部分组", "All groups")).tag("全部")
                    ForEach(live.groupList, id: \.self) { g in
                        Text("\(g) (\(live.channels.filter { $0.group == g }.count))").tag(g)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
                TextField(L.t("搜索频道", "Search channels"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 220, maxWidth: .infinity)
            }
            Divider()
            if filtered.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    if live.updating || live.discovering {
                        ProgressView()
                        Text(live.discovering ? live.discoverText : live.progressText).font(.callout).foregroundStyle(.secondary)
                    } else if live.channels.isEmpty {
                        Text(L.t("还没有频道列表", "No channels yet")).font(.callout).fontWeight(.medium)
                        Text(L.t("点「更新直播源」自动发现并验证公开直播源（约 40 秒）",
                                 "Click Update sources to discover and verify public live streams"))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(L.t("更新直播源", "Update sources")) { live.runUpdate() }
                            .disabled(live.updating || live.discovering || !live.cliAvailable)
                    } else {
                        Text(L.t("没有匹配的频道", "No matching channels"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 8)], spacing: 8) {
                        ForEach(filtered) { ch in
                            channelButton(ch)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
            }
            .padding(.horizontal, 18)
            .padding(.top, 30)
            .padding(.bottom, 16)
        }
        .frame(minWidth: 580, minHeight: 420)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSources) { LiveSourcesSheet() }
        .onAppear {
            live.loadChannels()
            live.autoUpdateIfNeeded()
        }
    }

    private func channelButton(_ ch: LiveChannel) -> some View {
        let playing = model.nowPlaying?.title == ch.name
        return Button {
            model.playLive(ch)
        } label: {
            VStack(spacing: 2) {
                Text(ch.name)
                    .font(.system(size: 13, weight: playing ? .semibold : .regular))
                    .lineLimit(1)
                if ch.sources.count > 1 {
                    Text(L.t("\(ch.sources.count) 路", "\(ch.sources.count) sources"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .padding(.horizontal, 6)
            .background(playing ? Color.accentColor.opacity(0.24) : EavesTheme.surface,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(playing ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ch.name)
        .help(ch.sources.first.map {
            "\($0.url)\n\($0.height.map { "\($0)p " } ?? "")\($0.codec ?? "")  \($0.ms ?? 0)ms"
        } ?? ch.name)
        .contextMenu {
            ForEach(Array(ch.sources.enumerated()), id: \.offset) { idx, src in
                Button(L.t("线路 \(idx + 1) · \(src.height.map { "\($0)p" } ?? "?") · \(src.ms ?? 0)ms",
                           "Source \(idx + 1) · \(src.height.map { "\($0)p" } ?? "?")")) {
                    model.playLive(ch, sourceIndex: idx)
                }
            }
        }
    }

    static func timeText(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: d)
    }
}

/// 「直播源」管理：内置源开关 + 自定义源（m3u 链接或本地文件路径）。
struct LiveSourcesSheet: View {
    @ObservedObject private var live = LiveService.shared
    @ObservedObject private var model = AppModel.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var newURL = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L.t("直播源", "Live sources")).font(.headline)
            Text(L.t("勾选参与自动发现的 M3U 列表；也可以加自己的源（m3u 链接或本地文件路径）。改完点「更新直播源」生效。",
                     "Enabled M3U lists are merged and verified when you update. Add your own m3u URL or local path."))
                .font(.caption).foregroundStyle(.secondary)
            List {
                ForEach(live.sources) { src in
                    HStack(spacing: 8) {
                        Toggle("", isOn: Binding(get: { src.isEnabled }, set: { _ in live.toggleSource(src.url) }))
                            .labelsHidden()
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(src.name).font(.system(size: 13))
                                if src.isCatalog {
                                    sourceBadge(L.t("目录", "Catalog"), color: .secondary)
                                } else if src.isDiscovered {
                                    sourceBadge(L.t("自动发现", "Auto"), color: .accentColor)
                                }
                                if src.isAutoFailed {
                                    sourceBadge(L.t("已停用", "Paused"), color: .orange)
                                }
                            }
                            Text(src.url)
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button(L.t("删除", "Delete")) { live.removeSource(src.url) }
                            .controlSize(.small)
                    }
                }
            }
            .frame(minHeight: 180)
            HStack(spacing: 8) {
                TextField(L.t("名称（可选）", "Name (optional)"), text: $newName).frame(width: 110)
                TextField(L.t("m3u 链接或本地路径", "m3u URL or local path"), text: $newURL)
                Button(L.t("选择文件…", "Local file…")) { importLocalFile() }
                    .help(L.t("选择本地 M3U / M3U8 播放列表文件作为直播源", "Pick a local M3U / M3U8 playlist file as a source"))
                Button(L.t("添加", "Add")) {
                    live.addSource(name: newName, url: newURL)
                    newName = ""
                    newURL = ""
                }
                .disabled(newURL.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack(alignment: .top, spacing: 9) {
                Toggle("", isOn: Binding(
                    get: { model.settings.liveAutoDiscover },
                    set: { model.setLiveAutoDiscover($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("自动联网寻找新源", "Auto-discover new sources"))
                        .font(.system(size: 12.5, weight: .medium))
                    Text(L.t("每 7 天从精选源目录和 GitHub 公开直播源仓库寻找新源；验证可用后才启用，连续 2 轮失效自动停用。",
                             "Every 7 days searches the curated catalog and public GitHub IPTV repos; only verified sources are enabled, auto-disabled after 2 failed runs."))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if live.discovering {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(live.discoverText).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(discoverSummary()).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        if let err = live.discoverError {
                            Text(err).font(.system(size: 10.5)).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Spacer(minLength: 6)
                Button(L.t("立即寻找新源", "Find now")) { live.discoverNow() }
                    .disabled(live.discovering || live.updating)
            }
            .padding(9)
            .background(Color.primary.opacity(0.035))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Toggle(L.t("每 24 小时自动更新", "Auto-update every 24h"), isOn: Binding(
                    get: { model.settings.liveAutoUpdate },
                    set: { model.setLiveAutoUpdate($0) }))
                Spacer()
                Button(L.t("完成", "Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 620, height: 560)
        .background(EavesWindowBackground())
        .preferredColorScheme(.dark)
    }

    private func sourceBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(color.opacity(0.12))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private func discoverSummary() -> String {
        guard let d = live.lastDiscoverAt else {
            return L.t("尚未寻找过新源", "No discovery run yet")
        }
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        let detail = L.t("新增 \(live.lastDiscoverAdded) 个源 · 忽略 \(live.lastDiscoverSkipped) 个",
                         "\(live.lastDiscoverAdded) added · \(live.lastDiscoverSkipped) skipped")
        return L.t("上次寻找：\(f.string(from: d)) · \(detail)",
                   "Last discovery: \(f.string(from: d)) · \(detail)")
    }

    /// 本地 M3U/M3U8 文件导入入口：选完直接作为启用的自定义源加入列表。
    private func importLocalFile() {
        let panel = NSOpenPanel()
        panel.title = L.t("选择本地 M3U 播放列表", "Choose a local M3U playlist")
        panel.prompt = L.t("导入", "Import")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            let typed = newName.trimmingCharacters(in: .whitespaces)
            let fallback = url.deletingPathExtension().lastPathComponent
            live.addSource(name: typed.isEmpty ? fallback : typed, url: url.path)
            newName = ""
            newURL = ""
        }
    }
}
