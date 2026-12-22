//
//  ClipboardViews.swift
//  eavesparrow
//
//  Stage 4 / C1：刘海「剪贴板」tab —— 历史列表、点条目写回剪贴板、删除、清空。
//

import AppKit
import SwiftUI

struct ClipboardView: View {
    @ObservedObject private var monitor = ClipboardMonitor.shared
    @State private var query = ""

    private var visibleItems: [ClipboardItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = monitor.displayItems
        guard !q.isEmpty else { return list }
        return list.filter { $0.snippet.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(L.t("剪贴板历史", "Clipboard history"))
                    .font(.system(size: 12, weight: .semibold))
                Text("\(monitor.items.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L.t("清空", "Clear")) { monitor.clearAll() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .disabled(monitor.items.isEmpty)
            }

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                TextField(L.t("搜索…", "Search…"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.07)))

            if monitor.items.isEmpty {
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
                if visibleItems.isEmpty {
                    Spacer()
                    Text(L.t("没有匹配的条目", "No matching items"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 3) {
                            ForEach(visibleItems.prefix(80)) { item in
                                row(item)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func row(_ item: ClipboardItem) -> some View {
        HStack(spacing: 8) {
            Group {
                if item.kind == "image", let img = monitor.image(for: item) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: item.iconName)
                        .font(.system(size: 11))
                }
            }
            .frame(width: 20, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(.secondary)

            Text(item.snippet)
                .font(.system(size: 12))
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.92))
            Spacer(minLength: 4)
            Text(Self.timeString(item.date))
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
            .help(item.pinned ? L.t("取消置顶", "Unpin") : L.t("置顶", "Pin"))
            Button {
                monitor.delete(item)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
        .contentShape(Rectangle())
        .onTapGesture { monitor.copy(item) }
        .help(L.t("点一下写回剪贴板", "Click to copy back to clipboard"))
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
