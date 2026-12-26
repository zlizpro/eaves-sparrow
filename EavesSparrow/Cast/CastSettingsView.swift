//
//  CastSettingsView.swift
//  eavesparrow
//
//  设置 → 投屏：投屏接收设置（DLNA / Cast / NVA / LocalSend）。
//  F1：投屏接收开关 / 设备名 / LocalSend / 协议开关。
//  F2：播放器 / 窗口大小位置 / 默认音量 / 置顶 / 硬解 / 轮播间隔 / 直播 M3U8 / 端口 / 消息窗口 / 配置目录。
//

import AppKit
import Defaults
import SwiftUI

struct CastSettings: View {
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var installer = PluginInstaller.shared
    @State private var nameDraft: String = ""
    @State private var portDraft: String = ""
    @State private var mpvPathDraft: String = ""
    @State private var blockedDraft: String = ""
    @State private var additionalDraft: String = ""
    @State private var showAdvancedCast = false

    var body: some View {
        Form {
            Section {
                Toggle("Cast receiver", isOn: Binding(
                    get: { model.isRunning },
                    set: { on in on ? model.start() : model.stop() }))
                HStack {
                    Text("Device name")
                    TextField("Device name", text: $nameDraft)
                        .onSubmit { applyName() }
                    Button("Rename") { applyName() }
                        .disabled(nameDraft.trimmingCharacters(in: .whitespaces).isEmpty
                                  || nameDraft == model.friendlyName)
                }
                if model.isRunning {
                    LabeledContent("DLNA HTTP port") {
                        Text(verbatim: String(model.castPort)).monospacedDigit()
                    }
                    if !model.addressText.isEmpty {
                        LabeledContent("Address") {
                            Text(model.addressText).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                }
                Toggle("Start receiving after launch", isOn: Binding(
                    get: { model.settings.autoStartCast },
                    set: { model.setAutoStartCast($0) }))
            } header: {
                Text("Cast receiver")
            } footer: {
                Text("Receive casts from phones on the same Wi‑Fi: DLNA video/photo/audio.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Google Cast", isOn: Binding(
                    get: { model.settings.castEnabled },
                    set: { on in
                        if on && CastService.resolveBinary() == nil {
                            startInstall(.castReceiver)
                        } else {
                            model.setCast(on)
                        }
                    }))
                castPluginRow
                Toggle(isOn: Binding(get: { model.settings.castReceiveEnabled }, set: { model.setCastReceive($0) })) {
                    Text(L.t("果多 / 云视听小电视投屏", "GuoDuo / Bilibili TV cast"))
                }
                if model.settings.castReceiveEnabled {
                    castPluginStatusRow
                }
                DisclosureGroup(L.t("高级设置（单独开关协议）", "Advanced (individual protocols)"), isExpanded: $showAdvancedCast) {
                    Toggle("Bilibili NVA", isOn: Binding(
                        get: { model.settings.nvaEnabled },
                        set: { model.setNVA($0) }))
                    Toggle(isOn: Binding(
                        get: { model.settings.guoduoEnabled },
                        set: { on in
                            if on && !PluginStore.shared.isInstalled(.lvguoCore) {
                                startInstall(.lvguoCore)
                            } else {
                                model.setGuoduo(on)
                            }
                        })) {
                        Text(L.t("果多 TV（GuoDuo）", "GuoDuo TV"))
                    }
                    pluginRow(.lvguoCore, sizeText: L.t("约 4 MB", "~4 MB"))
                    if model.settings.guoduoEnabled {
                        HStack {
                            Text(L.t("果多账号", "GuoDuo account"))
                            Spacer()
                            if model.guoduoAccountName.isEmpty {
                                Button(L.t("扫码登录…", "Sign in…")) { GuoDuoLoginController.shared.show() }
                            } else {
                                Text(model.guoduoAccountName).foregroundStyle(.secondary)
                                Button(L.t("退出登录", "Sign out")) {
                                    Task { await model.guoduoLogout() }
                                }
                            }
                        }
                    }
                }
                Toggle(isOn: Binding(
                    get: { model.settings.liveEnabled },
                    set: { on in
                        if on && !PluginStore.shared.isInstalled(.live) {
                            startInstall(.live)
                        } else {
                            model.setLive(on)
                        }
                    })) {
                    Text(L.t("电视直播（Live TV）", "Live TV"))
                }
                pluginRow(.live, sizeText: L.t("约 0.3 MB", "~0.3 MB"),
                          openLabel: L.t("直播管理", "Manage"),
                          openAction: { LiveWindowController.shared.show() })
            } header: {
                Text("Protocols")
            } footer: {
                Text(L.t("可选协议：Google Cast（接收器为按需插件，开启时自动下载安装）、哔哩必连、果多 TV（果多手机版可发现本机并接着播，使用 lvguo-core 插件，约 4 MB）、电视直播（live 插件自动发现并验证公开 IPTV 源，约 0.3 MB；安装后在灵动岛选台，可点「直播管理」订阅/编辑源）。AirPlay 由系统 AirPlay 接收器提供（macOS 12+）。",
                         "Optional protocols: Google Cast (its receiver is an on-demand plugin — enabling it downloads and installs it), Bilibili NVA, GuoDuo TV (the 果多 phone app discovers this Mac and hands episodes over; it uses the lvguo-core plugin, ~4 MB), and Live TV (the live plugin discovers and verifies public IPTV sources automatically, ~0.3 MB; pick channels from the notch island after installing, and use Manage to edit subscriptions). AirPlay is provided by the system AirPlay Receiver (macOS 12+)."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Player", selection: Binding(
                    get: { PlayerKind(rawValue: model.settings.player) ?? .embedded },
                    set: { kind in
                        if kind == .embedded && !MPVLoader.shared.load() {
                            startInstall(.libmpv)
                        } else {
                            model.setPlayer(kind)
                        }
                    })) {
                    ForEach(PlayerKind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                embeddedPluginRow
                externalPlayerStatus
                Picker("Window size", selection: Binding(
                    get: { model.settings.playerWindowSize },
                    set: { model.setPlayerWindowSize($0) })) {
                    Text("Small (640×360)").tag("small")
                    Text("Standard (960×540)").tag("standard")
                    Text("Large (1280×720)").tag("large")
                    Text("Auto (90% of screen)").tag("auto")
                    Text("Fullscreen").tag("fullscreen")
                }
                Picker("Window position", selection: Binding(
                    get: { model.settings.playerWindowPosition },
                    set: { model.setPlayerWindowPosition($0) })) {
                    Text("Center").tag("center")
                    Text("Top Right").tag("topRight")
                    Text("Top Left").tag("topLeft")
                    Text("Bottom Right").tag("bottomRight")
                    Text("Bottom Left").tag("bottomLeft")
                }
                HStack {
                    Text("Default volume")
                    Slider(value: Binding(
                        get: { Double(model.settings.defaultVolume) },
                        set: { model.setDefaultVolume(Int($0.rounded())) }), in: 0...100)
                    Text(verbatim: "\(model.settings.defaultVolume)").monospacedDigit().frame(width: 30, alignment: .trailing)
                }
                Stepper(value: Binding(
                    get: { model.settings.photoInterval },
                    set: { model.setPhotoInterval($0) }), in: 1...60) {
                    Text("Photo slideshow interval: \(model.settings.photoInterval) s")
                }
                Toggle("Keep player window on top", isOn: Binding(
                    get: { model.settings.ontop },
                    set: { model.setOntop($0) }))
                Toggle("Hardware decoding (hwdec)", isOn: Binding(
                    get: { model.settings.hwdecEnabled },
                    set: { model.setHwdec($0) }))
                Toggle("Force dedicated GPU", isOn: Binding(
                    get: { model.settings.forceDedicatedGPU },
                    set: { model.setForceDedicatedGPU($0) }))
                Toggle("Auto-copy link when opening in browser", isOn: Binding(
                    get: { model.settings.webAutoCopy },
                    set: { model.setWebAutoCopy($0) }))
                HStack {
                    Text("External mpv path")
                    TextField("Auto", text: $mpvPathDraft)
                        .onSubmit { model.setMpvPath(mpvPathDraft) }
                    Button("Apply") { model.setMpvPath(mpvPathDraft) }
                }
            } header: {
                Text("Playback")
            } footer: {
                Text("Player engine and window behavior for casted media.")
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text("HTTP port")
                    TextField("Auto", text: $portDraft)
                        .frame(width: 70)
                    Button("Apply") {
                        let trimmed = portDraft.trimmingCharacters(in: .whitespaces)
                        model.setPort(UInt16(trimmed) ?? 0)
                    }
                }
                HStack {
                    Button("Open config folder") { model.openConfigDirectory() }
                    Button("Open web admin") {
                        if let url = URL(string: "http://127.0.0.1:\(model.castPort)/") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .disabled(model.castPort == 0)
                    Button("Open messages window") {
                        MessageWindowController.shared.show()
                    }
                }
            } header: {
                Text("Advanced")
            } footer: {
                Text("Port 0 = automatic. Web admin and messages window are shared with the cast services.")
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text("Blocked interfaces")
                    TextField("e.g. utun0, awdl0", text: $blockedDraft)
                }
                HStack {
                    Text("Additional interfaces")
                    TextField("e.g. utun3", text: $additionalDraft)
                }
                HStack {
                    Spacer()
                    Button("Apply") {
                        model.setInterfaceFilters(
                            blocked: blockedDraft.split(separator: ",").map(String.init),
                            additional: additionalDraft.split(separator: ",").map(String.init))
                    }
                }
            } header: {
                Text("Network interfaces (SSDP)")
            } footer: {
                Text("Comma-separated interface names. Restart the cast receiver to apply.")
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            nameDraft = model.friendlyName
            portDraft = model.settings.port == 0 ? "" : String(model.settings.port)
            mpvPathDraft = model.settings.mpvPath
            blockedDraft = model.settings.blockedInterfaces.joined(separator: ", ")
            additionalDraft = model.settings.additionalInterfaces.joined(separator: ", ")
            Task { await installer.checkForUpdates() }
        }
        .onChange(of: model.friendlyName) { _, new in
            if nameDraft != new { nameDraft = new }
        }
        .navigationTitle("Cast")
    }

    @ViewBuilder
    private var externalPlayerStatus: some View {
        let kind = PlayerKind(rawValue: model.settings.player) ?? .embedded
        if kind == .mpv {
            let p = MPVProcessEngine.resolveMPVPath(configured: model.settings.mpvPath)
            HStack(spacing: 6) {
                Image(systemName: p != nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(p != nil ? .green : .orange)
                Text(p != nil
                     ? L.t("已自动检测到 mpv：\(p!)", "mpv detected: \(p!)")
                     : L.t("未检测到 mpv：可 brew install mpv、在下方填路径，或改用内嵌播放器插件",
                           "mpv not found: brew install mpv, set the path below, or use the embedded player plugin"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        } else if kind == .iina {
            let p = MPVProcessEngine.resolveIINAPath()
            HStack(spacing: 6) {
                Image(systemName: p != nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(p != nil ? .green : .orange)
                Text(p != nil
                     ? L.t("已自动检测到 IINA：\(p!)", "IINA detected: \(p!)")
                     : L.t("未检测到 IINA：请安装 IINA 或改用其他播放器",
                           "IINA not found: install IINA or use another player"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        }
    }

    // MARK: - 可选插件（一键下载 / 自动安装 / 自动启用）

    @ViewBuilder
    private var embeddedPluginRow: some View {
        pluginRow(.libmpv, sizeText: L.t("约 26 MB", "~26 MB"))
    }

    @ViewBuilder
    private var castPluginRow: some View {
        pluginRow(.castReceiver, sizeText: L.t("约 8.8 MB", "~8.8 MB"))
    }

    @ViewBuilder
    private func pluginRow(_ kind: PluginKind, sizeText: String,
                           openLabel: String? = nil, openAction: (() -> Void)? = nil) -> some View {
        if let v = installer.installed[kind] {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                Text(L.t("已安装 v\(v)", "Installed v\(v)"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if let newV = installer.outdated[kind] {
                    Text(L.t("有新版本 v\(newV)", "v\(newV) available"))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                }
                Spacer()
                if installer.outdated[kind] != nil {
                    Button(L.t("更新", "Update")) { startInstall(kind) }
                        .controlSize(.small)
                }
                if let openLabel, let openAction {
                    Button(openLabel) { openAction() }
                        .controlSize(.small)
                }
                Button(L.t("移除", "Remove")) { installer.uninstall(kind) }
                    .controlSize(.small)
            }
        } else {
            switch installer.state(kind) {
            case .downloading(let p):
                HStack(spacing: 6) {
                    if p > 0 {
                        ProgressView(value: p).frame(width: 110)
                        Text("\(Int((p * 100).rounded()))%")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    } else {
                        ProgressView().controlSize(.small)
                        Text(L.t("正在下载 \(kind.title)…", "Downloading \(kind.title)…"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            case .installing:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L.t("正在安装…", "Installing…"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            case .failed(let msg):
                HStack(spacing: 6) {
                    Text(msg).font(.system(size: 12)).foregroundStyle(.red).lineLimit(2)
                    Spacer()
                    Button(L.t("重试", "Retry")) { startInstall(kind) }
                        .controlSize(.small)
                }
            default:
                HStack(spacing: 6) {
                    Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary)
                    Text(L.t("\(kind.title) 插件（\(sizeText)）", "\(kind.title) plugin (\(sizeText))"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L.t("下载并启用", "Download & Enable")) { startInstall(kind) }
                        .controlSize(.small)
                }
            }
        }
    }


    @ViewBuilder
    private var castPluginStatusRow: some View {
        switch installer.state(.lvguoCore) {
        case .downloading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L.t("正在自动安装果多取流核心插件…（基础投屏已可用）", "Installing GuoDuo core plugin… (basic casting is already available)"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        case .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L.t("正在安装果多取流核心插件…（基础投屏已可用）", "Installing GuoDuo core plugin… (basic casting is already available)"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        case .failed(let msg):
            HStack(spacing: 6) {
                Text(L.t("果多遥控/选剧暂不可用（基础投屏可用）：\(msg)", "GuoDuo remote/browse unavailable (basic cast works): \(msg)"))
                    .font(.caption).foregroundStyle(.orange).lineLimit(2)
                Spacer()
                Button(L.t("重试", "Retry")) { startInstall(.lvguoCore) }.controlSize(.small)
            }
        default:
            if let v = installer.installed[.lvguoCore] {
                Text(L.t("果多遥控/选剧/进度已启用 · 取流核心 v\(v)（基础投屏始终可用）",
                         "GuoDuo remote/browse/progress enabled · core v\(v) (basic cast always works)"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Text(L.t("基础投屏已可用；果多遥控/选剧需安装取流核心插件（约 4 MB）",
                             "Basic casting works; GuoDuo remote/browse needs the core plugin (~4 MB)"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L.t("安装", "Install")) { startInstall(.lvguoCore) }.controlSize(.small)
                }
            }
        }
    }

    /// 一键：下载 → 校验 → 安装 → 自动切到该播放器 / 打开协议开关（无需重启）
    private func startInstall(_ kind: PluginKind) {
        installer.clearFailure(kind)
        let wasInstalled = installer.installed[kind] != nil   // 更新时不强制切换播放器 / 改开关
        Task { @MainActor in
            await installer.install(kind)
            guard installer.installed[kind] != nil, !wasInstalled else { return }
            switch kind {
            case .libmpv:
                model.setPlayer(.embedded)
            case .castReceiver:
                model.setCast(true)
            case .lvguoCore:
                model.setGuoduo(true)
            case .live:
                model.setLive(true)
            }
        }
    }

    private func applyName() {
        let n = nameDraft.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != model.friendlyName else { return }
        model.applyName(n)
    }
}
