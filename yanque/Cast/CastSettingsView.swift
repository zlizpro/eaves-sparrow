//
//  CastSettingsView.swift
//  yanque
//
//  设置 → 投屏：幕投（Macast Next）融合后的投屏接收设置。
//  F1：DLNA 接收开关 / 设备名 / LocalSend 文件传送 / 协议开关（Cast、NVA、AirPlay）。
//

import Defaults
import SwiftUI

struct CastSettings: View {
    @ObservedObject private var model = AppModel.shared
    @State private var nameDraft: String = ""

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
                Toggle("AirPlay (UxPlay component)", isOn: Binding(
                    get: { model.settings.airplayEnabled },
                    set: { model.setAirPlay($0) }))
            } header: {
                Text("Protocols")
            } footer: {
                Text("Optional protocols ported from Macast Next. AirPlay audio/video needs the optional UxPlay component.")
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { nameDraft = model.friendlyName }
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
