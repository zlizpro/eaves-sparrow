//
//  CastPanelView.swift
//  eavesparrow
//
//  刘海「投屏」tab：状态行 + 左卡片（等待投屏 / 正在播放）+ 右「接收设置」列。
//  v0.2.3 视觉改版：状态胶囊 / 地址可复制 / 收敛红色按钮 / 卡片化 / 统一下拉。
//

import AppKit
import SwiftUI

struct CastPanelView: View {
    @ObservedObject private var model = AppModel.shared
    @State private var copied = false

    private let brandGreen = Color(red: 0.49, green: 0.88, blue: 0.60)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusRow
            HStack(alignment: .top, spacing: 12) {
                nowPlayingCard
                    .frame(maxWidth: .infinity, alignment: .leading)
                settingsColumn
                    .frame(width: 252, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 2)
    }

    // MARK: - 状态行

    private var statusRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.isRunning ? Color.green : Color(white: 0.38))
                .frame(width: 9, height: 9)
                .shadow(color: model.isRunning ? Color.green.opacity(0.55) : .clear, radius: 4)
            Text(model.friendlyName)
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
                .layoutPriority(1)
            statusChip
            if model.isRunning, !model.addressText.isEmpty {
                Button {
                    copyAddress()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(copied ? L.t("已复制", "Copied") : model.addressText)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L.t("复制投屏地址", "Copy cast address"))
            }
            Spacer(minLength: 4)
            castToggleButton
        }
    }

    private var statusChip: some View {
        Text(model.isRunning ? L.t("接收中", "Receiving") : L.t("已停止", "Stopped"))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(model.isRunning ? brandGreen : Color.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(model.isRunning ? Color.green.opacity(0.15) : Color.white.opacity(0.08))
            )
            .fixedSize()
    }

    private var castToggleButton: some View {
        Button {
            model.toggle()
        } label: {
            Label(model.isRunning ? L.t("停止投屏", "Stop casting") : L.t("开始投屏", "Start casting"),
                  systemImage: model.isRunning ? "stop.fill" : "play.fill")
                .font(.system(size: 13, weight: .semibold))
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .tint(model.isRunning ? Color.red : Color.accentColor)
    }

    private func copyAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.addressText, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copied = false
        }
    }

    // MARK: - 左卡片（等待投屏 / 正在播放）

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.075), Color.white.opacity(0.035)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
            )
    }

    @ViewBuilder
    private var nowPlayingCard: some View {
        if let np = model.nowPlaying, np.transport == .playing || np.transport == .pausedPlayback {
            playingCard(np)
        } else {
            idleCard
        }
    }

    private var idleCard: some View {
        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(0.08))
                .frame(width: 34, height: 34)
                .overlay(
                    Image(systemName: "airplayvideo")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                )
            VStack(alignment: .leading, spacing: 3) {
                Text(model.isRunning ? L.t("等待投屏…", "Waiting for casts…") : L.t("投屏已关闭", "Casting is off"))
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                if model.isRunning {
                    Text(L.t("在手机投屏列表里选择「\(model.friendlyName)」",
                             "Pick “\(model.friendlyName)” in your phone's cast list"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    protocolChips
                        .padding(.top, 2)
                } else {
                    Text(L.t("点右上角「开始投屏」", "Press Start casting above"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var protocolChips: some View {
        HStack(spacing: 6) {
            pchip("DLNA")
            if model.settings.castEnabled { pchip("Google Cast") }
            if model.settings.nvaEnabled { pchip("NVA") }
            if model.settings.guoduoEnabled { pchip(L.t("果多", "GuoDuo")) }
        }
    }

    private func pchip(_ t: String) -> some View {
        Text(t)
            .font(.system(size: 11))
            .foregroundStyle(Color.white.opacity(0.62))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .fixedSize()
    }

    private func playingCard(_ np: NowPlaying) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08))
                if model.audioMode, let c = model.audioCover {
                    Image(nsImage: c)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 68, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    Image(systemName: "airplayvideo")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 68, height: 68)

            VStack(alignment: .leading, spacing: 4) {
                Text(np.title)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
                Text("\(np.source) · \(np.transportLabel)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if model.photoMode && model.photoCount > 0 {
                    HStack(spacing: 6) {
                        Button(L.t("◀ 上一张", "◀ Prev")) { model.photoStep(-1) }
                            .controlSize(.small)
                        Button(L.t("下一张 ▶", "Next ▶")) { model.photoStep(1) }
                            .controlSize(.small)
                        Button(model.photoAuto ? L.t("⏸ 轮播中", "⏸ Slideshow") : L.t("▶ 自动轮播", "▶ Slideshow")) {
                            model.togglePhotoAuto()
                        }
                        .controlSize(.small)
                        Spacer(minLength: 0)
                        Text("\(model.photoIndex + 1) / \(model.photoCount)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ProgressView(value: np.duration > 0 ? min(np.position / np.duration, 1) : 0)
                        .controlSize(.small)
                    HStack {
                        Text(formatTime(np.position))
                        Spacer()
                        Text(formatTime(np.duration))
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Button {
                        model.togglePlayPause()
                    } label: {
                        Label(np.transport == .playing ? L.t("暂停", "Pause") : L.t("播放", "Play"),
                              systemImage: np.transport == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    Button {
                        model.stopPlayback()
                    } label: {
                        Label(L.t("停止", "Stop"), systemImage: "stop.fill")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    // MARK: - 右「接收设置」列

    private var settingsColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L.t("接收设置", "RECEIVE SETTINGS"))
                .font(.system(size: 11, weight: .semibold))
                .kerning(1.1)
                .foregroundStyle(Color.white.opacity(0.4))
                .padding(.leading, 2)
                .padding(.bottom, 1)

            settingRow(L.t("接收协议", "Protocol")) {
                panelSelect(
                    options: [
                        .init(id: "dlna", title: "DLNA"),
                        .init(id: "dlna+cast", title: "DLNA + Cast"),
                        .init(id: "dlna+nva", title: "DLNA + NVA"),
                        .init(id: "dlna+cast+nva", title: "DLNA + Cast + NVA"),
                    ],
                    selected: protocolSelection.wrappedValue,
                    onSelect: { protocolSelection.wrappedValue = $0 }
                )
            }
            settingRow(L.t("播放器", "Player")) {
                panelSelect(
                    options: PlayerKind.allCases.map { .init(id: $0.rawValue, title: $0.title) },
                    selected: model.playerKind.rawValue,
                    onSelect: { id in
                        if let k = PlayerKind.allCases.first(where: { $0.rawValue == id }) { model.setPlayer(k) }
                    }
                )
            }
            if model.liveChannels.isEmpty {
                HStack(spacing: 6) {
                    Text(L.t("直播频道", "Live channel"))
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(L.t("去设置→投屏添加", "Add in Settings → Cast"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(height: 30)
            } else {
                settingRow(L.t("直播频道", "Live channel")) {
                    panelSelect(
                        options: [.init(id: "", title: L.t("选择频道…", "Pick a channel…"))]
                            + model.liveChannels.map { .init(id: $0.url, title: $0.title) },
                        selected: liveSelection.wrappedValue ?? "",
                        onSelect: { id in
                            if id.isEmpty { return }
                            liveSelection.wrappedValue = id
                        }
                    )
                }
            }
        }
    }

    private func settingRow<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            control()
        }
    }

    private struct SelectOption: Identifiable {
        let id: String
        let title: String
    }

    /// 统一外观的下拉菜单（30pt 高 / 160 宽 / 白 8.5% 底 / 右对齐 chevron）
    private func panelSelect(options: [SelectOption], selected: String, onSelect: @escaping (String) -> Void) -> some View {
        let current = options.first(where: { $0.id == selected })?.title ?? options.first?.title ?? ""
        return Menu {
            ForEach(options) { o in
                Button {
                    onSelect(o.id)
                } label: {
                    if o.id == selected {
                        Label(o.title, systemImage: "checkmark")
                    } else {
                        Text(o.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(current)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            .font(.system(size: 13.5))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(width: 160, height: 30)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.085)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: - 绑定（同幕投 MenuBarView）

    private var protocolSelection: Binding<String> {
        Binding(
            get: {
                var tags = ["dlna"]
                if model.settings.castEnabled { tags.append("cast") }
                if model.settings.nvaEnabled { tags.append("nva") }
                return tags.joined(separator: "+")
            },
            set: { v in
                model.setCast(v.contains("cast"))
                model.setNVA(v.contains("nva"))
            }
        )
    }

    private var liveSelection: Binding<String?> {
        Binding(
            get: {
                switch model.nowPlaying?.transport {
                case .playing, .pausedPlayback: return model.nowPlaying?.url
                default: return nil
                }
            },
            set: { url in
                guard let url = url, let ch = model.liveChannels.first(where: { $0.url == url }) else { return }
                model.playLive(ch)
            }
        )
    }
}


// MARK: - 主页投屏播放卡（投屏期间替换音乐播放器）

struct CastHomePlayerView: View {
    @ObservedObject private var model = AppModel.shared

    var body: some View {
        if let np = model.nowPlaying {
            HStack(spacing: 14) {
                cover
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Image(systemName: "airplayvideo")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                        Text(np.title.isEmpty ? L.t("正在投屏", "Casting") : np.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(np.transportLabel)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Text(np.source)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                    if model.photoMode && model.photoCount > 0 {
                        HStack(spacing: 8) {
                            Button(L.t("◀ 上一张", "◀ Prev")) { model.photoStep(-1) }
                            Button(L.t("下一张 ▶", "Next ▶")) { model.photoStep(1) }
                            Button(model.photoAuto ? L.t("⏸ 轮播中", "⏸ Slideshow") : L.t("▶ 自动轮播", "▶ Slideshow")) {
                                model.togglePhotoAuto()
                            }
                            Spacer()
                            Text("\(model.photoIndex + 1) / \(model.photoCount)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        .controlSize(.small)
                    } else {
                        // 进度条（只读）
                        GeometryReader { geo in
                            let frac = np.duration > 0 ? min(max(np.position / np.duration, 0), 1) : 0
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.18)).frame(height: 5)
                                Capsule().fill(Color.white.opacity(0.85)).frame(width: max(4, geo.size.width * frac), height: 5)
                            }
                            .frame(maxHeight: .infinity, alignment: .center)
                        }
                        .frame(height: 12)
                        HStack {
                            Text(formatTime(np.position))
                            Spacer()
                            Text(formatTime(np.duration))
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        if model.audioMode {
                            Button {
                                model.audioPrevious()
                            } label: {
                                Label(L.t("上一首", "Prev"), systemImage: "backward.fill")
                            }
                            .buttonStyle(.bordered)
                            .tint(.white.opacity(0.5))
                            .foregroundStyle(.white.opacity(0.85))
                            .disabled(!model.audioHasPrev)
                        }
                        Button {
                            model.togglePlayPause()
                        } label: {
                            Label(np.transport == .playing ? L.t("暂停", "Pause") : L.t("播放", "Play"),
                                  systemImage: np.transport == .playing ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.white.opacity(0.18))
                        .foregroundStyle(.white)
                        if model.audioMode {
                            Button {
                                model.audioNextTrack()
                            } label: {
                                Label(L.t("下一首", "Next"), systemImage: "forward.fill")
                            }
                            .buttonStyle(.bordered)
                            .tint(.white.opacity(0.5))
                            .foregroundStyle(.white.opacity(0.85))
                            .disabled(!model.audioHasNext)
                        }
                        Button {
                            model.stopPlayback()
                        } label: {
                            Label(L.t("停止", "Stop"), systemImage: "stop.fill")
                        }
                        .buttonStyle(.bordered)
                        .tint(.white.opacity(0.5))
                        .foregroundStyle(.white.opacity(0.85))
                        Spacer(minLength: 0)
                    }
                    .controlSize(.regular)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13)
                .fill(Color.white.opacity(0.08))
            if model.audioMode, let c = model.audioCover {
                Image(nsImage: c)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 128, height: 128)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
            } else {
                Image(systemName: "airplayvideo")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: 128, height: 128)
    }
}
