//
//  CastPanelView.swift
//  eavesparrow
//
//  刘海「投屏」tab（方案 A）：把幕投的菜单栏面板横排塞进灵动岛展开区（640×146）。
//  状态行 + 左「正在播放」卡片 + 右「快捷设置」列（协议/文件传送/播放器/直播/消息）。
//

import AppKit
import SwiftUI

struct CastPanelView: View {
    @ObservedObject private var model = AppModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            statusRow
            HStack(alignment: .top, spacing: 10) {
                nowPlayingCard
                    .frame(maxWidth: .infinity, alignment: .leading)
                settingsColumn
                    .frame(width: 344, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 2)
    }

    // MARK: - 状态行

    private var statusRow: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.isRunning ? Color.green : Color.secondary)
                .frame(width: 10, height: 10)
            Text(model.friendlyName)
                .font(.system(size: 18, weight: .semibold))
                .lineLimit(1)
            Text(model.isRunning ? L.t("正在接收投屏", "Receiving casts") : L.t("已停止", "Stopped"))
                .font(.system(size: 14))
                .foregroundStyle(model.isRunning ? Color.green : Color.secondary)
            if model.isRunning, !model.addressText.isEmpty {
                Text(model.addressText)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                model.toggle()
            } label: {
                Label(model.isRunning ? L.t("停止投屏", "Stop casting") : L.t("开始投屏", "Start casting"),
                      systemImage: model.isRunning ? "stop.fill" : "play.fill")
                    .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .tint(model.isRunning ? Color.red : Color.accentColor)
        }
    }

    // MARK: - 正在播放卡片

    @ViewBuilder
    private var nowPlayingCard: some View {
        if let np = model.nowPlaying, np.transport == .playing || np.transport == .pausedPlayback {
            VStack(alignment: .leading, spacing: 4) {
                Text(np.title)
                    .font(.system(size: 19, weight: .semibold))
                    .lineLimit(1)
                Text("\(np.source) · \(np.transportLabel)")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if model.photoMode && model.photoCount > 0 {
                    HStack(spacing: 4) {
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
                            .font(.system(size: 13, design: .monospaced))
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
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Button {
                        model.togglePlayPause()
                    } label: {
                        Label(np.transport == .playing ? L.t("暂停", "Pause") : L.t("播放", "Play"),
                              systemImage: np.transport == .playing ? "pause.fill" : "play.fill")
                    }
                    .controlSize(.regular)
                    .font(.system(size: 14))
                    Button {
                        model.stopPlayback()
                    } label: {
                        Label(L.t("停止", "Stop"), systemImage: "stop.fill")
                    }
                    .controlSize(.regular)
                    .font(.system(size: 14))
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.isRunning ? L.t("等待投屏…", "Waiting for casts…") : L.t("投屏已关闭", "Casting is off"))
                    .font(.system(size: 19, weight: .medium))
                if model.isRunning {
                    Text(L.t("在手机投屏列表里选择 \(model.friendlyName)",
                             "Pick \(model.friendlyName) in your phone's cast list"))
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text(L.t("点右上角「开始投屏」", "Press Start casting above"))
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        }
    }

    // MARK: - 快捷设置列

    private var settingsColumn: some View {
        VStack(alignment: .leading, spacing: 5) {
            settingRow(L.t("接收协议", "Protocol")) {
                Picker("", selection: protocolSelection) {
                    Text("DLNA").tag("dlna")
                    Text("DLNA + Cast").tag("dlna+cast")
                    Text("DLNA + NVA").tag("dlna+nva")
                    Text("DLNA + Cast + NVA").tag("dlna+cast+nva")
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.regular)
                .font(.system(size: 14))
                .frame(width: 190, alignment: .trailing)
            }
            settingRow(L.t("播放器", "Player")) {
                Picker("", selection: Binding(get: { model.playerKind }, set: { model.setPlayer($0) })) {
                    ForEach(PlayerKind.allCases, id: \.self) { k in
                        Text(k.title).tag(k)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.regular)
                .font(.system(size: 14))
                .frame(width: 190, alignment: .trailing)
            }
            if model.liveChannels.isEmpty {
                HStack(spacing: 6) {
                    Text(L.t("直播", "Live")).font(.system(size: 17)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(L.t("列表为空（去设置→投屏添加）", "Empty (add in Settings → Cast)"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                settingRow(L.t("直播频道", "Live channel")) {
                    Picker("", selection: liveSelection) {
                        Text(L.t("选择频道…", "Pick a channel…")).tag(String?.none)
                        ForEach(model.liveChannels, id: \.id) { ch in
                            Text(ch.title).tag(Optional(ch.url))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.regular)
                    .font(.system(size: 14))
                    .frame(width: 190, alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder
    private func settingRow<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            control()
        }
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
