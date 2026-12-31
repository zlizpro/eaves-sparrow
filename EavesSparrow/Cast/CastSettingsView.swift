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
    @ObservedObject private var castPlus = CastPlusService.shared
    @ObservedObject private var trust = CastTrustStore.shared
    @State private var nameDraft: String = ""
    @State private var portDraft: String = ""
    @State private var mpvPathDraft: String = ""
    @State private var blockedDraft: String = ""
    @State private var additionalDraft: String = ""
    @State private var openCard: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                categoryTitle(L.t("基础", "Basics"))
                receiverCard
                trustCard

                categoryTitle(L.t("投屏协议", "Protocols"))
                phoneCastCard
                googleCastCard
                castPlusCard
                liveCard

                categoryTitle(L.t("播放", "Playback"))
                playbackCard

                categoryTitle(L.t("高级", "Advanced"))
                advancedCard
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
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
        .navigationTitle(L.t("投屏", "Cast"))
    }

    private func categoryTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 4).padding(.top, 2)
    }

    private func card<Content: View>(_ id: String, icon: String, tint: Color, title: String, subtitle: String,
                                     @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    openCard = (openCard == id ? nil : id)
                }
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                        if !subtitle.isEmpty {
                            Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(openCard == id ? 90 : 0))
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if openCard == id {
                Divider().padding(.horizontal, 12)
                VStack(alignment: .leading, spacing: 10) { content() }
                    .padding(12)
                    .toggleStyle(.switch)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var trustCard: some View {
        let pairURL = "http://" + ((model.addressText.components(separatedBy: " · ").first ?? "").isEmpty
                                    ? "127.0.0.1:0" : (model.addressText.components(separatedBy: " · ").first ?? "")) + "/pair"
        card("trust", icon: "key.fill", tint: .orange,
             title: L.t("投屏配对", "Cast pairing"),
             subtitle: L.t("首次投屏需要配对确认；已配对设备可查看并移除", "Pair once before casting; paired devices can be viewed and removed")) {
            Toggle(L.t("投屏需要配对", "Require pairing"), isOn: Binding(get: { trust.pairingRequired }, set: { trust.setPairingRequired($0) }))
            if let code = trust.pairingCode {
                Text(L.t("配对码", "Pairing code") + "  " + code)
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                caption(L.t("在手机浏览器打开 \(pairURL) 输入配对码，5 分钟内有效", "Open \(pairURL) on the phone and enter the code (valid 5 minutes)"))
            } else {
                caption(L.t("Cast+ 配对成功会自动信任手机；DLNA / NVA 手机可在浏览器打开 \(pairURL) 输入配对码",
                            "Cast+ pairing trusts the phone automatically; for DLNA / NVA open \(pairURL) in the phone browser"))
            }
            HStack {
                Spacer()
                Button(L.t("生成配对码", "New code")) { _ = trust.startPairing() }
                    .controlSize(.small)
            }
            if trust.devices.isEmpty {
                caption(L.t("暂无已配对设备", "No paired devices yet"))
            } else {
                ForEach(trust.devices) { dev in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(dev.name) · \(dev.protocolName)").font(.system(size: 12, weight: .medium))
                            Text(dev.ip).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L.t("移除", "Remove")) { trust.remove(ip: dev.ip) }
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    @ViewBuilder private var receiverCard: some View {
        card("receiver", icon: "dot.radiowaves.left.and.right", tint: .green,
             title: L.t("接收服务", "Cast receiver"),
             subtitle: model.isRunning
                ? L.t("运行中", "Running") + (model.castPort != 0 ? " · HTTP \(model.castPort)" : "") + (model.addressText.isEmpty ? "" : " · \(model.addressText)")
                : L.t("已停止", "Stopped")) {
            Toggle(L.t("接收服务", "Cast receiver"), isOn: Binding(
                get: { model.isRunning },
                set: { on in on ? model.start() : model.stop() }))
            HStack {
                Text(L.t("设备名称", "Device name"))
                TextField(L.t("设备名称", "Device name"), text: $nameDraft)
                    .onSubmit { applyName() }
                Button(L.t("改名", "Rename")) { applyName() }
                    .disabled(nameDraft.trimmingCharacters(in: .whitespaces).isEmpty || nameDraft == model.friendlyName)
            }
            if model.isRunning {
                LabeledContent(L.t("DLNA HTTP 端口", "DLNA HTTP port")) {
                    Text(verbatim: String(model.castPort)).monospacedDigit()
                }
                if !model.addressText.isEmpty {
                    LabeledContent(L.t("地址", "Address")) {
                        Text(model.addressText).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }
            Toggle(L.t("启动后自动开始接收投屏", "Start receiving after launch"), isOn: Binding(
                get: { model.settings.autoStartCast },
                set: { model.setAutoStartCast($0) }))
            caption(L.t("接收同一 Wi‑Fi 下手机的 DLNA 视频/图片/音频投屏。", "Receive DLNA video/photo/audio casts from phones on the same Wi‑Fi."))
        }
    }

    @ViewBuilder private var phoneCastCard: some View {
        card("phone", icon: "play.tv", tint: .blue,
             title: L.t("手机投屏（云视听小电视 / 果多）", "Phone casting (Bilibili TV / GuoDuo)"),
             subtitle: model.settings.castReceiveEnabled
                ? L.t("已启用", "Enabled") + (model.guoduoAccountName.isEmpty ? "" : " · \(model.guoduoAccountName)")
                : L.t("已关闭", "Off")) {
            Toggle(L.t("手机投屏（云视听小电视 / 果多）", "Phone casting (Bilibili TV / GuoDuo)"), isOn: Binding(
                get: { model.settings.castReceiveEnabled }, set: { model.setCastReceive($0) }))
            if installer.installed[.lvguoCore] != nil || lvguoPluginBusy {
                castPluginStatusRow
            }
            if model.settings.castReceiveEnabled && installer.installed[.lvguoCore] != nil {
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
            caption(L.t("手机哔哩哔哩 / 云视听小电视 / 果多投屏列表可搜到本机。", "Discoverable in 云视听小电视 / Bilibili / 果多 cast lists."))
        }
    }

    @ViewBuilder private var googleCastCard: some View {
        if installer.installed[.castReceiver] != nil {
            card("googlecast", icon: "tv", tint: .indigo, title: "Google Cast",
                 subtitle: model.settings.castEnabled
                    ? L.t("已启用", "Enabled") + (model.castPort != 0 ? " · :\(model.castPort)" : "")
                    : L.t("已关闭", "Off")) {
                Toggle("Google Cast", isOn: Binding(
                    get: { model.settings.castEnabled },
                    set: { on in
                        if on && CastService.resolveBinary() == nil { startInstall(.castReceiver) }
                        else { model.setCast(on) }
                    }))
                castPluginRow
                caption(L.t("外挂 Go cast-receiver 接收器；需手机端支持 Cast。", "External Go cast-receiver; requires Cast support on the phone."))
            }
        }
    }

    @ViewBuilder private var castPlusCard: some View {
        if installer.installed[.castplus] != nil {
            card("castplus", icon: "iphone.radiowaves.left.and.right", tint: .orange,
                 title: L.t("Cast+（华为鸿蒙无线投屏）", "Cast+ (HarmonyOS)"),
                 subtitle: castPlusSummary()) {
                Toggle(L.t("Cast+（华为鸿蒙无线投屏）", "Cast+ (HarmonyOS)"), isOn: Binding(
                    get: { model.settings.castPlusEnabled },
                    set: { on in
                        if on && !PluginStore.shared.isInstalled(.castplus) { startInstall(.castplus) }
                        else { model.setCastPlus(on) }
                    }))
                pluginRow(.castplus, sizeText: L.t("约 2.2 MB · 双架构", "~2.2 MB · universal"))
                if model.settings.castPlusEnabled {
                    HStack(spacing: 6) {
                        Image(systemName: castPlus.lastError == nil ? (castPlus.isPlaying ? "play.circle.fill" : "antenna.radiowaves.left.and.right") : "exclamationmark.triangle.fill")
                            .foregroundStyle(castPlus.lastError == nil ? .green : .orange)
                        Text(castPlus.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        Spacer()
                        if castPlus.isRunning {
                            Button(L.t("重启", "Restart")) { model.castPlusPluginDidChange() }.controlSize(.small)
                        }
                    }
                    if let code = castPlus.pin {
                        HStack(spacing: 8) {
                            Image(systemName: "key.fill").foregroundStyle(.orange)
                            Text(L.t("配对码", "PIN")).font(.caption).foregroundStyle(.secondary)
                            Text(code).font(.system(size: 18, weight: .bold, design: .monospaced))
                            if let ip = castPlus.pairingIP { Text(ip).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                        }
                    }
                    if !castPlus.statsText.isEmpty {
                        Text(castPlus.statsText).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    LabeledContent(L.t("绑定状态", "Pairing binding")) {
                        Text(castPlus.bindingText).font(.caption).foregroundStyle(.secondary)
                    }
                    if !castPlus.endpointText.isEmpty {
                        LabeledContent(L.t("本机监听", "Listening")) {
                            Text(castPlus.endpointText).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    Picker(L.t("画质档位（切换后重连）", "Quality (reconnect after change)"), selection: Binding(
                        get: { model.settings.castPlusProfile },
                        set: { model.setCastPlusProfile($0) })) {
                        ForEach(CastPlusProfile.all) { p in Text(p.title).tag(p.id) }
                    }
                    Picker(L.t("画面比例", "Video view mode"), selection: Binding(
                        get: { model.settings.castPlusViewMode },
                        set: { model.setCastPlusViewMode($0) })) {
                        Text(L.t("自动裁剪黑边", "Auto crop sides")).tag("auto")
                        Text(L.t("裁剪黑边", "Trim sides")).tag("trim-sides")
                        Text(L.t("柔化侧边", "Soften sides")).tag("soft-sides")
                        Text(L.t("紧凑（单应用）", "Compact (single app)")).tag("compact")
                    }
                    Toggle(L.t("默认开启反控（窗口内按 C 可临时开关）", "Reverse control on by default (toggle with C in window)"), isOn: Binding(
                        get: { model.settings.castPlusMirrorControl },
                        set: { model.setCastPlusMirrorControl($0) }))
                    HStack(spacing: 8) {
                        Button(L.t("重置配对身份", "Reset device identity")) { castPlus.resetIdentity() }
                            .controlSize(.small)
                        Button(L.t("打开数据目录", "Open data folder")) { castPlus.openDataDir() }
                            .controlSize(.small)
                        Spacer()
                    }
                    caption(L.t("反控：左键点击/长按/拖动、滚轮、方向键、右键或 Esc 返回；C 开关反控，F 全屏，M 静音，W 切换比例。首次配对后自动免输码重连；占用 UDP 5684 / TCP 62110，与 CastPlus.app 及另一宿主互斥（只能开一个）。",
                                "Reverse control: click/long-press/drag, scroll, arrow keys, right-click or Esc for back; C toggles control, F fullscreen, M mute, W switches aspect. After first pairing it reconnects PIN-free. Uses UDP 5684 / TCP 62110; only one Cast+ receiver may run."))
                }
                caption(L.t("鸿蒙手机「控制中心 → 无线投屏」可搜到本机；首次输 6 位配对码，之后自动重连。",
                            "HarmonyOS Control Center → Wireless Projection discovers this Mac; enter the 6-digit PIN once, then it reconnects automatically."))
            }
        }
    }

    private func castPlusSummary() -> String {
        if castPlus.isPlaying { return L.t("投屏中", "Casting") }
        if castPlus.isRunning { return L.t("等待手机投屏", "Waiting for phone") }
        if let err = castPlus.lastError { return err }
        return model.settings.castPlusEnabled ? L.t("已启用", "Enabled") : L.t("已关闭", "Off")
    }

    @ViewBuilder private var liveCard: some View {
        if installer.installed[.live] != nil {
            card("live", icon: "tv.inset.filled", tint: .purple,
                 title: L.t("电视直播（Live TV）", "Live TV"),
                 subtitle: model.settings.liveEnabled ? L.t("已启用", "Enabled") : L.t("已关闭", "Off")) {
                Toggle(L.t("电视直播（Live TV）", "Live TV"), isOn: Binding(
                    get: { model.settings.liveEnabled },
                    set: { on in
                        if on && !PluginStore.shared.isInstalled(.live) { startInstall(.live) }
                        else { model.setLive(on) }
                    }))
                pluginRow(.live, sizeText: L.t("约 0.3 MB", "~0.3 MB"),
                          openLabel: L.t("直播管理", "Manage"),
                          openAction: { LiveWindowController.shared.show() })
                caption(L.t("自动发现并验证公开 IPTV 源，按分组选台。", "Auto-discovers and verifies public IPTV sources with grouped channels."))
            }
        }
    }

    @ViewBuilder private var playbackCard: some View {
        let playerTitle = (PlayerKind(rawValue: model.settings.player) ?? .mpv).title
        card("playback", icon: "play.rectangle.on.rectangle", tint: .blue,
             title: L.t("播放与窗口", "Playback & window"),
             subtitle: "\(playerTitle) · \(windowSizeLabel())") {
            Picker(L.t("播放器", "Player"), selection: Binding(
                get: { PlayerKind(rawValue: model.settings.player) ?? .embedded },
                set: { kind in
                    if kind == .embedded && !MPVLoader.shared.load() { startInstall(.libmpv) }
                    else { model.setPlayer(kind) }
                })) {
                ForEach(PlayerKind.allCases.filter { $0 != .embedded || installer.installed[.libmpv] != nil }, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            if installer.installed[.libmpv] != nil { embeddedPluginRow }
            externalPlayerStatus
            Picker(L.t("窗口大小", "Window size"), selection: Binding(
                get: { model.settings.playerWindowSize },
                set: { model.setPlayerWindowSize($0) })) {
                Text(L.t("小 (640×360)", "Small (640×360)")).tag("small")
                Text(L.t("标准 (960×540)", "Standard (960×540)")).tag("standard")
                Text(L.t("大 (1280×720)", "Large (1280×720)")).tag("large")
                Text(L.t("自动（屏幕 90%）", "Auto (90% of screen)")).tag("auto")
                Text(L.t("全屏", "Fullscreen")).tag("fullscreen")
            }
            Picker(L.t("窗口位置", "Window position"), selection: Binding(
                get: { model.settings.playerWindowPosition },
                set: { model.setPlayerWindowPosition($0) })) {
                Text(L.t("居中", "Center")).tag("center")
                Text(L.t("右上", "Top Right")).tag("topRight")
                Text(L.t("左上", "Top Left")).tag("topLeft")
                Text(L.t("右下", "Bottom Right")).tag("bottomRight")
                Text(L.t("左下", "Bottom Left")).tag("bottomLeft")
            }
            HStack {
                Text(L.t("默认音量", "Default volume"))
                Slider(value: Binding(
                    get: { Double(model.settings.defaultVolume) },
                    set: { model.setDefaultVolume(Int($0.rounded())) }), in: 0...100)
                Text(verbatim: "\(model.settings.defaultVolume)").monospacedDigit().frame(width: 30, alignment: .trailing)
            }
            Stepper(value: Binding(
                get: { model.settings.photoInterval },
                set: { model.setPhotoInterval($0) }), in: 1...60) {
                Text(L.t("图片轮播间隔：\(model.settings.photoInterval) 秒", "Photo slideshow interval: \(model.settings.photoInterval) s"))
            }
            Toggle(L.t("播放窗口置顶", "Keep player window on top"), isOn: Binding(
                get: { model.settings.ontop }, set: { model.setOntop($0) }))
            Toggle(L.t("硬件解码 (hwdec)", "Hardware decoding (hwdec)"), isOn: Binding(
                get: { model.settings.hwdecEnabled }, set: { model.setHwdec($0) }))
            Toggle(L.t("强制使用独显 (mpv)", "Force dedicated GPU"), isOn: Binding(
                get: { model.settings.forceDedicatedGPU }, set: { model.setForceDedicatedGPU($0) }))
            Toggle(L.t("用浏览器打开时自动复制链接", "Auto-copy link when opening in browser"), isOn: Binding(
                get: { model.settings.webAutoCopy }, set: { model.setWebAutoCopy($0) }))
            HStack {
                Text(L.t("外部 mpv 路径", "External mpv path"))
                TextField(L.t("自动", "Auto"), text: $mpvPathDraft)
                    .onSubmit { model.setMpvPath(mpvPathDraft) }
                Button(L.t("应用", "Apply")) { model.setMpvPath(mpvPathDraft) }
            }
            caption(L.t("投屏媒体的播放引擎与窗口行为。", "Player engine and window behavior for casted media."))
        }
    }

    private func windowSizeLabel() -> String {
        switch model.settings.playerWindowSize {
        case "small": return L.t("小窗口", "Small")
        case "standard": return L.t("标准窗口", "Standard")
        case "large": return L.t("大窗口", "Large")
        case "fullscreen": return L.t("全屏", "Fullscreen")
        default: return L.t("自动窗口", "Auto")
        }
    }

    @ViewBuilder private var advancedCard: some View {
        card("advanced", icon: "gearshape.2", tint: .gray,
             title: L.t("高级", "Advanced"),
             subtitle: L.t("HTTP 端口 · 配置文件 · 网络接口", "HTTP port · config · network interfaces")) {
            HStack {
                Text(L.t("HTTP 端口", "HTTP port"))
                TextField(L.t("自动", "Auto"), text: $portDraft)
                    .frame(width: 70)
                Button(L.t("应用", "Apply")) {
                    let trimmed = portDraft.trimmingCharacters(in: .whitespaces)
                    model.setPort(UInt16(trimmed) ?? 0)
                }
            }
            caption(L.t("0 = 自动分配。消息窗口与投屏服务共用此 HTTP 端口。", "0 = automatic. The messages window and cast services share this HTTP port."))
            HStack(spacing: 8) {
                Button(L.t("打开配置文件夹", "Open config folder")) { model.openConfigDirectory() }
                Button(L.t("打开消息窗口", "Open messages window")) { MessageWindowController.shared.show() }
            }
            Divider()
            HStack {
                Text(L.t("屏蔽的网卡", "Blocked interfaces"))
                TextField("utun0, awdl0", text: $blockedDraft)
            }
            HStack {
                Text(L.t("额外使用的网卡", "Additional interfaces"))
                TextField("utun3", text: $additionalDraft)
            }
            HStack {
                Spacer()
                Button(L.t("应用网卡设置", "Apply interfaces")) {
                    model.setInterfaceFilters(
                        blocked: blockedDraft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) },
                        additional: additionalDraft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
                }
            }
            caption(L.t("逗号分隔网卡名（SSDP）；重启投屏接收后生效。", "Comma-separated interface names (SSDP); restart the cast receiver to apply."))
        }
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
                Text(L.t("正在后台安装果多取流核心插件…（云视听投屏已可用）", "Installing GuoDuo core plugin… (Bilibili TV casting is already available)"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        case .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L.t("正在安装果多取流核心插件…（云视听投屏已可用）", "Installing GuoDuo core plugin… (Bilibili TV casting is already available)"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        case .failed(let msg):
            HStack(spacing: 6) {
                Text(L.t("果多搜索/遥控暂不可用（云视听投屏可用）：\(msg)", "GuoDuo search/remote unavailable (Bilibili TV casting works): \(msg)"))
                    .font(.caption).foregroundStyle(.orange).lineLimit(2)
                Spacer()
                Button(L.t("重试", "Retry")) { startInstall(.lvguoCore) }.controlSize(.small)
            }
        default:
            if let v = installer.installed[.lvguoCore] {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    Text(L.t("果多取流核心插件 v\(v) 已安装", "GuoDuo core plugin v\(v) installed"))
                        .font(.caption).foregroundStyle(.secondary)
                    if let newV = installer.outdated[.lvguoCore] {
                        Text(L.t("有新版本 v\(newV)", "v\(newV) available"))
                            .font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button(L.t("更新", "Update")) { startInstall(.lvguoCore) }.controlSize(.small)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary)
                    Text(L.t("果多取流核心插件：未安装（约 4 MB；云视听投屏仍可用）",
                             "GuoDuo core plugin: not installed (~4 MB; Bilibili TV casting still works)"))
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
            case .castplus:
                model.setCastPlus(true)
            default:
                break
            }
        }
    }

    private var lvguoPluginBusy: Bool {
        switch installer.state(.lvguoCore) {
        case .downloading, .installing, .failed: return true
        default: return false
        }
    }

    private func applyName() {
        let n = nameDraft.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != model.friendlyName else { return }
        model.applyName(n)
    }
}
