//
//  CastSettingsView.swift
//  yanque
//
//  设置 → 投屏：幕投（Macast Next）融合后的投屏接收设置。
//  F1：投屏接收开关 / 设备名 / LocalSend / 协议开关。
//  F2：播放器 / 窗口大小位置 / 默认音量 / 置顶 / 硬解 / 轮播间隔 / 直播 M3U8 / 端口 / 消息窗口 / 配置目录。
//

import AppKit
import Defaults
import SwiftUI

struct CastSettings: View {
    @ObservedObject private var model = AppModel.shared
    @State private var nameDraft: String = ""
    @State private var portDraft: String = ""
    @State private var liveText: String = ""
    @State private var liveLoaded = false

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
                    if model.localSendRunning {
                        LabeledContent("LocalSend port") {
                            Text(verbatim: String(model.localSendPort)).monospacedDigit()
                        }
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
                Text("Receive casts from phones on the same Wi‑Fi: DLNA video/photo/audio, plus LocalSend file transfer.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("LocalSend file transfer", isOn: Binding(
                    get: { model.settings.localSendEnabled },
                    set: { model.setLocalSend($0) }))
            } header: {
                Text("File transfer")
            } footer: {
                Text("LocalSend-compatible receiving (port 53317). Files land in the shelf inbox.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Google Cast", isOn: Binding(
                    get: { model.settings.castEnabled },
                    set: { model.setCast($0) }))
                Toggle("Bilibili NVA", isOn: Binding(
                    get: { model.settings.nvaEnabled },
                    set: { model.setNVA($0) }))
            } header: {
                Text("Protocols")
            } footer: {
                Text("Optional protocols ported from Macast Next. AirPlay uses the system AirPlay Receiver (macOS 12+, System Settings → General → AirDrop & Handoff).")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Player", selection: Binding(
                    get: { PlayerKind(rawValue: model.settings.player) ?? .embedded },
                    set: { model.setPlayer($0) })) {
                    ForEach(PlayerKind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                Picker("Window size", selection: Binding(
                    get: { model.settings.playerWindowSize },
                    set: { model.setPlayerWindowSize($0) })) {
                    Text("Small").tag("small")
                    Text("Standard").tag("standard")
                    Text("Large").tag("large")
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
            } header: {
                Text("Playback")
            } footer: {
                Text("Player engine and window behavior for casted media.")
                    .foregroundStyle(.secondary)
            }

            Section {
                if model.liveChannels.isEmpty {
                    Text("No channels yet. Add #EXTINF lines below.")
                        .foregroundStyle(.secondary).font(.caption)
                } else {
                    ForEach(model.liveChannels) { ch in
                        Button {
                            model.playLive(ch)
                        } label: {
                            Label(ch.title, systemImage: "play.circle")
                        }
                        .buttonStyle(.plain)
                    }
                }
                TextEditor(text: $liveText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 90)
                    .disabled(!liveLoaded)
                HStack {
                    Button("Save live playlist") {
                        model.saveLivePlaylist(liveText)
                    }
                    Spacer()
                }
            } header: {
                Text("Live channels (M3U8)")
            } footer: {
                Text("Each channel: a #EXTINF:-1,Name line followed by its stream URL.")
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
        }
        .onAppear {
            nameDraft = model.friendlyName
            portDraft = model.settings.port == 0 ? "" : String(model.settings.port)
            liveText = (try? String(contentsOf: LivePlaylist.fileURL, encoding: .utf8)) ?? ""
            liveLoaded = true
            model.reloadLive()
        }
        .onChange(of: model.friendlyName) { _, new in
            if nameDraft != new { nameDraft = new }
        }
        .navigationTitle("Cast")
    }

    private func applyName() {
        let n = nameDraft.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != model.friendlyName else { return }
        model.applyName(n)
    }
}
