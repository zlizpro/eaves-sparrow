//
//  ClipboardViews.swift
//  eavesparrow
//
//  Stage 4 / C1（Maccy 风格强化）：刘海「剪贴板」tab
//  - 键盘流：↑↓ 选择、↩ 复制并收起、⌥↩ 粘贴、⌥⇧↩ 无格式粘贴、⌥⌫ 删除、⌥P 置顶、⌥1…9 置顶项直选
//  - 搜索：精确 / 模糊 / 正则 / 混合；命中高亮；搜索范围含全文 + 文件名 + 图片 OCR 标题
//  - 右键菜单：复制 / 粘贴 / 无格式粘贴 / 置顶 / 查看详情 / 删除
//

import AppKit
import Defaults
import SwiftUI

enum ClipboardSearch {
    static func results(items: [ClipboardItem], query: String, mode: String) -> [ClipboardItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return items }
        let lower = q.lowercased()
        switch mode {
        case "regex":
            guard let re = try? NSRegularExpression(pattern: q, options: [.caseInsensitive]) else { return [] }
            return items.filter { it in
                let blob = it.searchBlob
                return re.firstMatch(in: blob, range: NSRange(blob.startIndex..., in: blob)) != nil
            }
        case "fuzzy":
            return scored(items, q)
        case "mixed":
            let exact = items.filter { $0.searchBlob.contains(lower) }
            return exact.isEmpty ? scored(items, q) : exact
        default:
            return items.filter { $0.searchBlob.contains(lower) }
        }
    }

    private static func scored(_ items: [ClipboardItem], _ q: String) -> [ClipboardItem] {
        items.compactMap { it -> (ClipboardItem, Double)? in
            guard let s = fuzzyScore(q, in: it.searchBlob) else { return nil }
            return (it, s)
        }
        .sorted { $0.1 > $1.1 }
        .map { $0.0 }
    }

    static func fuzzyScore(_ q: String, in s: String) -> Double? {
        let qChars = Array(q.lowercased())
        guard !qChars.isEmpty else { return 0 }
        let sChars = Array(s.prefix(4000))
        var qi = 0
        var score = 0.0
        var lastHit = -2
        for (i, ch) in sChars.enumerated() where qi < qChars.count {
            if ch == qChars[qi] {
                score += 1.0
                if i == lastHit + 1 { score += 2.0 }
                lastHit = i
                qi += 1
            }
        }
        return qi == qChars.count ? score : nil
    }
}

struct ClipboardView: View {
    @EnvironmentObject private var vm: EavesSparrowViewModel
    @ObservedObject private var monitor = ClipboardMonitor.shared
    @State private var query = ""
    @State private var selectedID: UUID?
    @State private var previewItem: ClipboardItem?
    @State private var keyMonitor: Any?
    @FocusState private var searchFocused: Bool

    private var visibleItems: [ClipboardItem] {
        ClipboardSearch.results(items: monitor.displayItems, query: query,
                                mode: Defaults[.clipboardSearchMode])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            searchBar

            if let p = previewItem {
                detailView(p)
            } else if monitor.items.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.35))
                    Text(L.t("复制文本 / 图片 / 文件后，历史会出现在这里", "Copied text / images / files show up here"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                let list = visibleItems
                if list.isEmpty {
                    Spacer()
                    Text(L.t("没有匹配的条目", "No matching items"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: 3) {
                                ForEach(list.prefix(120)) { item in
                                    row(item)
                                        .id(item.id)
                                }
                            }
                        }
                        .onChange(of: selectedID) { _, id in
                            if let id = id {
                                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id, anchor: .center) }
                            }
                        }
                    }
                }
                if !list.isEmpty {
                    Text(L.t("↑↓ 选择 · ↩ 复制 · ⌥↩ 粘贴 · ⌥⇧↩ 纯文本 · ⌥⌫ 删除 · ⌥P 置顶 · ⌥1‑9 置顶项",
                             "↑↓ select · ↩ copy · ⌥↩ paste · ⌥⇧↩ paste plain · ⌥⌫ delete · ⌥P pin · ⌥1‑9 pinned"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.horizontal, 4)
        .onAppear {
            if previewItem == nil { selectedID = visibleItems.first?.id }
            installKeyMonitor()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                searchFocused = true
            }
        }
        .onDisappear {
            removeKeyMonitor()
            previewItem = nil
        }
    }

    // MARK: - header / search

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(L.t("剪贴板历史", "Clipboard history"))
                .font(.system(size: 12, weight: .semibold))
            Text("\(monitor.items.count)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            if !Defaults[.clipboardCaptureEnabled] {
                Text(L.t("已暂停", "Paused"))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.orange.opacity(0.18)))
            }
            Spacer()
            Button {
                Defaults[.clipboardCaptureEnabled].toggle()
            } label: {
                Image(systemName: Defaults[.clipboardCaptureEnabled] ? "pause.circle" : "play.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Defaults[.clipboardCaptureEnabled] ? Color.white.opacity(0.7) : Color.green)
            }
            .buttonStyle(.plain)
            .help(Defaults[.clipboardCaptureEnabled] ? L.t("暂停记录", "Pause recording") : L.t("继续记录", "Resume recording"))
            Menu {
                Button(L.t("清空（保留置顶）", "Clear (keep pinned)")) { monitor.clearAll() }
                    .disabled(monitor.items.allSatisfy { $0.pinned })
                Button(L.t("全部清空（含置顶）", "Clear all (including pinned)"), role: .destructive) {
                    monitor.clearAllIncludingPinned()
                }
                .disabled(monitor.items.isEmpty)
            } label: {
                Text(L.t("清空", "Clear")).font(.system(size: 11))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .foregroundStyle(.secondary)
            .disabled(monitor.items.isEmpty)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            TextField(L.t("搜索…", "Search…"), text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .focused($searchFocused)
            if Defaults[.clipboardSearchMode] != "exact" {
                Text(modeLabel)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.07)))
        .contentShape(Rectangle())
        .onTapGesture { searchFocused = true }
    }

    private var modeLabel: String {
        switch Defaults[.clipboardSearchMode] {
        case "fuzzy": return L.t("模糊", "fuzzy")
        case "regex": return L.t("正则", "regex")
        case "mixed": return L.t("混合", "mixed")
        default: return ""
        }
    }

    // MARK: - rows

    @ViewBuilder
    private func row(_ item: ClipboardItem) -> some View {
        let isSel = selectedID == item.id
        HStack(spacing: 7) {
            Group {
                if item.kind == "image", let img = monitor.image(for: item) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else if let appIcon = monitor.sourceAppIcon(for: item) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: item.iconName)
                        .font(.system(size: 11))
                }
            }
            .frame(width: 20, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(.secondary)

            snippetText(item)
                .font(.system(size: 12))
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.92))

            Spacer(minLength: 4)

            if item.copyCount > 1 {
                Text("×\(item.copyCount)")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if item.hasRichText {
                Image(systemName: "textformat")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
                    .help(L.t("含富文本格式", "Rich text"))
            }
            if item.pinned, let k = item.pinKey {
                Text("⌥\(k)")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Capsule().fill(Color.yellow.opacity(0.15)))
            }
            Text(Self.timeString(item.lastActive))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
            Button {
                monitor.togglePin(item)
            } label: {
                Image(systemName: item.pinned ? "pin.fill" : "pin")
                    .font(.system(size: 10))
                    .foregroundStyle(item.pinned ? Color.yellow : Color.white.opacity(0.35))
            }
            .buttonStyle(.plain)
            .help(item.pinned ? L.t("取消置顶 ⌥P", "Unpin ⌥P") : L.t("置顶 ⌥P", "Pin ⌥P"))
            Button {
                monitor.delete(item)
                if selectedID == item.id { selectedID = visibleItems.first?.id }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6)
            .fill(isSel ? Color.accentColor.opacity(0.28) : Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(isSel ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            selectedID = item.id
            monitor.copy(item)
        }
        .help(Self.tooltip(item))
        .contextMenu {
            Button(L.t("复制", "Copy")) { monitor.copy(item) }
            Button(L.t("复制并粘贴（⌥↩）", "Copy & Paste (⌥↩)")) { triggerPaste(item, plain: false) }
            Button(L.t("无格式粘贴（⌥⇧↩）", "Paste without Formatting (⌥⇧↩)")) { triggerPaste(item, plain: true) }
            Divider()
            Button(item.pinned ? L.t("取消置顶（⌥P）", "Unpin (⌥P)") : L.t("置顶（⌥P）", "Pin (⌥P)")) {
                monitor.togglePin(item)
            }
            Button(L.t("查看详情", "Preview")) { previewItem = item }
            Divider()
            Button(L.t("删除（⌥⌫）", "Delete (⌥⌫)"), role: .destructive) {
                monitor.delete(item)
                if selectedID == item.id { selectedID = visibleItems.first?.id }
            }
        }
    }

    private func snippetText(_ item: ClipboardItem) -> Text {
        let base = item.snippet
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Defaults[.clipboardSearchMode] != "regex",
              !q.isEmpty,
              let r = base.range(of: q, options: [.caseInsensitive]) else {
            return Text(base)
        }
        let pre = String(base[..<r.lowerBound])
        let mid = String(base[r])
        let post = String(base[r.upperBound...])
        return Text(pre) + Text(mid).foregroundStyle(Color.accentColor).bold() + Text(post)
    }

    private static func tooltip(_ item: ClipboardItem) -> String {
        switch item.kind {
        case "text":
            let t = item.text ?? ""
            return t.count > 1200 ? String(t.prefix(1200)) + "…" : t
        case "image":
            let ocr = item.ocrTitle.map { "\n" + L.t("识别文字：", "OCR: ") + $0 } ?? ""
            return L.t("图片（右键 → 查看详情可看大图）", "Image (context menu → Preview)") + ocr
        case "files":
            return (item.files ?? []).joined(separator: "\n")
        default:
            return item.snippet
        }
    }

    // MARK: - detail preview

    @ViewBuilder
    private func detailView(_ item: ClipboardItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    previewItem = nil
                } label: {
                    Label(L.t("返回", "Back"), systemImage: "chevron.left")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                Text(item.kind == "image" ? L.t("图片详情", "Image") : item.kind == "files" ? L.t("文件列表", "Files") : L.t("全文", "Full text"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Button(L.t("复制", "Copy")) { monitor.copy(item) }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
            }

            if item.kind == "image" {
                if let img = monitor.fullImage(for: item) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                if let o = item.ocrTitle, !o.isEmpty {
                    ScrollView { Text(o).font(.system(size: 11)).textSelection(.enabled) }
                }
            } else if item.kind == "files" {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(item.files ?? [], id: \.self) { path in
                            Text(path)
                                .font(.system(size: 10.5, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else {
                ScrollView {
                    Text(item.text ?? "")
                        .font(.system(size: 11.5))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 4)
    }

    // MARK: - actions

    private func item(in list: [ClipboardItem], id: UUID?) -> ClipboardItem? {
        guard let id = id else { return list.first }
        return list.first(where: { $0.id == id }) ?? list.first
    }

    private func moveSelection(_ delta: Int, in list: [ClipboardItem]) {
        guard !list.isEmpty else { return }
        if let id = selectedID, let idx = list.firstIndex(where: { $0.id == id }) {
            let n = min(max(idx + delta, 0), list.count - 1)
            selectedID = list[n].id
        } else {
            selectedID = (delta >= 0 ? list.first : list.last)?.id
        }
    }

    private func copySelectedAndClose(in list: [ClipboardItem]) {
        guard let it = item(in: list, id: selectedID) else { return }
        monitor.copy(it)
        vm.close()
        if Defaults[.clipboardAutoPaste] {
            performPasteAfterClose()
        }
    }

    private func triggerPaste(_ it: ClipboardItem, plain: Bool) {
        monitor.copy(it, plainTextOnly: plain)
        vm.close()
        performPasteAfterClose()
    }

    private func performPasteAfterClose() {
        guard ClipboardPaster.promptAccessibilityIfNeeded() else {
            Notifier.notify(title: AppIdentity.name,
                            body: L.t("自动粘贴需要「辅助功能」权限（系统设置 → 隐私与安全性 → 辅助功能）",
                                      "Auto-paste needs Accessibility permission (System Settings → Privacy & Security → Accessibility)"),
                            target: .settings)
            return
        }
        // 让前台回到刚才的 App，再注入 ⌘V
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            if NSApp.isActive { NSApp.deactivate() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            ClipboardPaster.paste()
        }
    }

    // MARK: - keyboard monitor

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard vm.notchState == .open, previewItem == nil else { return event }
            return handleKey(event)
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection([.option, .shift, .command, .control])
        if flags.contains(.command) || flags.contains(.control) { return event }
        let opt = flags.contains(.option)
        let list = visibleItems

        switch event.keyCode {
        case 125: // ↓
            if opt { return event }
            moveSelection(1, in: list); return nil
        case 126: // ↑
            if opt { return event }
            moveSelection(-1, in: list); return nil
        case 36, 76: // return / keypad enter
            guard let it = item(in: list, id: selectedID) else { return event }
            if opt && flags.contains(.shift) {
                triggerPaste(it, plain: true); return nil
            } else if opt {
                triggerPaste(it, plain: false); return nil
            } else {
                copySelectedAndClose(in: list); return nil
            }
        case 51, 117: // delete / forward delete
            if opt {
                if let it = item(in: list, id: selectedID) {
                    monitor.delete(it)
                    selectedID = visibleItems.first?.id
                }
                return nil
            }
            return event
        case 35: // P
            if opt {
                if let it = item(in: list, id: selectedID) { monitor.togglePin(it) }
                return nil
            }
            return event
        default:
            if opt, let digit = Self.digit(forKeyCode: event.keyCode) {
                if let it = monitor.pinnedItem(forKey: digit) {
                    monitor.copy(it)
                    selectedID = it.id
                }
                return nil
            }
            return event
        }
    }

    private static func digit(forKeyCode code: UInt16) -> String? {
        switch code {
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 23: return "5"
        case 22: return "6"
        case 26: return "7"
        case 28: return "8"
        case 25: return "9"
        default: return nil
        }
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
