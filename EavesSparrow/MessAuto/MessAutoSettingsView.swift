//
//  MessAutoSettingsView.swift
//  eavesparrow
//
//  设置 → 工具 → 验证码（MessAuto 复刻的插件设置页）。
//

import Defaults
import SwiftUI

struct MessAutoSettingsView: View {
    var openPermissions: () -> Void = {}

    @Default(.messAutoEnabled) private var enabled
    @Default(.messAutoAutoPaste) private var autoPaste
    @Default(.messAutoAutoEnter) private var autoEnter
    @Default(.messAutoDirectInput) private var directInput
    @Default(.messAutoFloatingWindow) private var floatingWindow
    @Default(.messAutoListenMessages) private var listenMessages
    @Default(.messAutoListenMail) private var listenMail
    @Default(.messAutoListenNotifications) private var listenNotifications
    @Default(.messAutoKeywords) private var keywords
    @Default(.messAutoRegex) private var regex

    @ObservedObject private var manager = MessAutoManager.shared
    @ObservedObject private var permModel = PermissionsCenterModel.shared

    @State private var newKeyword = ""
    @State private var testInput = "【腾讯云】验证码：134560，5分钟内有效，请勿泄漏"
    @State private var testResult: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $enabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L.t("启用验证码提取", "Enable verification code extraction"))
                        Text(L.t("监听「信息」与「邮件」里到达的验证码", "Watch incoming codes in Messages and Mail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(L.t("功能", "Feature"))
            } footer: {
                Text(L.t("需要「完全磁盘访问」读取信息库与邮件，以及「辅助功能」自动填入。",
                         "Needs Full Disk Access to read Messages and Mail, and Accessibility to fill codes."))
                    .foregroundStyle(.secondary)
            }

            Section {
                toggleRow(L.t("自动粘贴", "Auto Paste"),
                          L.t("检测到验证码后自动按 ⌘V 粘贴", "Paste with ⌘V when a code is detected"),
                          isOn: $autoPaste)
                toggleRow(L.t("自动回车", "Auto Enter"),
                          L.t("粘贴或输入后自动按 Return", "Press Return after paste or typing"),
                          isOn: $autoEnter)
                toggleRow(L.t("直接输入", "Direct Input"),
                          L.t("逐字键入验证码，不占用剪贴板", "Type the code without touching the clipboard"),
                          isOn: $directInput)
                toggleRow(L.t("悬浮窗", "Floating Window"),
                          L.t("在光标旁弹出验证码小窗（开启时不自动粘贴）", "Show a small code panel near the cursor (no auto paste while on)"),
                          isOn: $floatingWindow)
            } header: {
                Text(L.t("投递", "Delivery"))
            }

            Section {
                toggleRow(L.t("监听短信", "Listen Messages"),
                          L.t("监控「信息」(Messages)", "Watch Messages"),
                          isOn: $listenMessages)
                toggleRow(L.t("监听邮件", "Listen Mail"),
                          L.t("监控「邮件」(Mail)", "Watch Mail"),
                          isOn: $listenMail)
                toggleRow(L.t("监听通知", "Listen Notifications"),
                          L.t("监控系统通知（其他邮箱 / 聊天 App 里的验证码）", "Watch system notifications (other mail / chat apps)"),
                          isOn: $listenNotifications)
            } header: {
                Text(L.t("监听", "Sources"))
            } footer: {
                Text(L.t("邮件类来源读本地缓存、通知源读系统通知中心库（同样需完全磁盘访问）；信息 / 邮件自己的通知自动跳过，避免重复。",
                         "Mail sources read local caches, the notification source reads the system Notification Center store (also needs Full Disk Access); Messages/Mail's own notifications are skipped to avoid duplicates."))
                    .foregroundStyle(.secondary)
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L.t("关键词（触发词）", "Keywords (trigger words)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    MessAutoFlowLayout(spacing: 6) {
                        ForEach(keywords, id: \.self) { kw in
                            HStack(spacing: 4) {
                                Text(kw).font(.system(size: 12)).lineLimit(1)
                                Button {
                                    removeKeyword(kw)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12)))
                        }
                    }
                    HStack(spacing: 6) {
                        TextField(L.t("添加关键词", "Add keyword"), text: $newKeyword)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { addKeyword() }
                        Button(L.t("添加", "Add")) { addKeyword() }
                            .disabled(newKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    Text(L.t("验证码正则", "Code regex"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("", text: $regex)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        Button(L.t("恢复默认", "Reset")) { regex = MessAutoDefaults.defaultRegex }
                    }
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    Text(L.t("试一下", "Try it"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("", text: $testInput)
                            .textFieldStyle(.roundedBorder)
                        Button(L.t("试一下", "Try")) { runTest() }
                    }
                    if let result = testResult {
                        Text(result)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(result.hasPrefix("→") ? Color.green : Color.orange)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text(L.t("识别规则", "Recognition"))
            }

            Section {
                HStack(spacing: 6) {
                    statusText(L.t("信息库", "Messages DB"), ok: manager.diagnostics.messagesDBReadable)
                    Text("·").foregroundStyle(.secondary)
                    statusText(manager.diagnostics.mailDirName.map { L.t("邮件目录 \($0)", "Mail \($0)") }
                                  ?? L.t("邮件目录", "Mail dir"),
                               ok: manager.diagnostics.mailReadable)
                    Text("·").foregroundStyle(.secondary)
                    statusText(L.t("通知库", "Notification DB"), ok: manager.diagnostics.notificationsReadable)
                    Spacer()
                    Text(lastReadText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(L.t("刷新", "Refresh")) {
                        manager.refreshDiagnostics()
                        Task { await permModel.refresh() }
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 6) {
                    statusText(L.t("完全磁盘访问", "Full Disk Access"),
                               ok: permModel.states[.fullDiskAccess] == .authorized)
                    Text("·").foregroundStyle(.secondary)
                    statusText(L.t("辅助功能", "Accessibility"),
                               ok: permModel.states[.accessibility] == .authorized)
                    Spacer()
                    Button(L.t("权限中心…", "Permissions…")) { openPermissions() }
                        .controlSize(.small)
                }
            } header: {
                Text(L.t("自检", "Diagnostics"))
            }
        }
        .navigationTitle(L.t("验证码", "Verification Codes"))
        .onAppear {
            manager.applySettings()
            manager.refreshDiagnostics()
            Task { await permModel.refresh() }
        }
        .onChange(of: enabled) { manager.applySettings() }
        .onChange(of: listenMessages) { manager.applySettings() }
        .onChange(of: listenMail) { manager.applySettings() }
        .onChange(of: listenNotifications) { manager.applySettings() }
    }

    // MARK: - 小部件

    @ViewBuilder
    private func toggleRow(_ title: String, _ desc: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func statusText(_ label: String, ok: Bool) -> some View {
        Text("\(label) \(ok ? "✓" : "✗")")
            .font(.system(size: 12))
            .foregroundStyle(ok ? Color.green : Color.orange)
    }

    private var lastReadText: String {
        guard let date = manager.diagnostics.lastReadAt else { return L.t("最近读取 —", "Last read —") }
        return L.t("最近读取 ", "Last read ") + Self.relativeText(date)
    }

    private func addKeyword() {
        let kw = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty, !keywords.contains(kw) else { return }
        keywords.append(kw)
        newKeyword = ""
    }

    private func removeKeyword(_ kw: String) {
        keywords.removeAll { $0 == kw }
    }

    private func runTest() {
        let res = FeatureRuntime.shared.call(.featureMessauto, [
            "op": "parse", "text": testInput, "keywords": keywords, "regex": regex,
        ])
        let code = res?["code"] as? String
        testResult = code.map { "→ \($0)" } ?? L.t("未提取到验证码", "No code extracted")
        // 提出来就直接弹一次悬浮窗预览（开了「悬浮窗」开关时）
        if let code, floatingWindow {
            FloatingCodePanelController.shared.show(code: code, source: L.t("测试", "Test"), autoEnter: false)
        }
    }

    private static func relativeText(_ date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return L.t("\(seconds) 秒前", "\(seconds)s ago") }
        let minutes = seconds / 60
        if minutes < 60 { return L.t("\(minutes) 分钟前", "\(minutes)m ago") }
        let hours = minutes / 60
        return L.t("\(hours) 小时前", "\(hours)h ago")
    }
}


/// 关键词 chips 的流式布局：按内容固有宽度排、排不下就换行（不截断长词）。
struct MessAutoFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for sv in subviews {
            let s = sv.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxWidth { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
        return CGSize(width: proposal.width ?? max(x - spacing, 0), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for sv in subviews {
            let s = sv.sizeThatFits(.unspecified)
            if x > 0, x + s.width > bounds.width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            sv.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}
