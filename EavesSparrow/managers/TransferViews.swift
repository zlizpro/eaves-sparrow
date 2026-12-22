//
//  TransferViews.swift
//  eavesparrow
//
//  扫码网页传的 UI：二维码生成（CoreImage）+ 刘海面板 + 设置页。
//

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Defaults
import SwiftUI

// MARK: - 二维码

enum TransferQR {
    /// 生成清晰的二维码 NSImage（整数倍放大，配合 .interpolation(.none)）
    static func image(for string: String, side: CGFloat) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let out = filter.outputImage else { return nil }
        let extent = out.extent.integral
        let scale = max(1, floor(side / max(extent.width, 1)))
        let scaled = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}

struct TransferQRCodeView: View {
    let string: String
    var side: CGFloat = 104

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white)
            if let img = TransferQR.image(for: string, side: side) {
                Image(nsImage: img)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: side - 16, height: side - 16)
            }
        }
        .frame(width: side, height: side)
    }
}

// MARK: - 刘海面板（收件箱 tab 里激活互传时显示）

struct TransferPanelView: View {
    @ObservedObject private var session = TransferSession.shared

    var body: some View {
        HStack(spacing: 14) {
            TransferQRCodeView(string: session.url?.absoluteString ?? "", side: 104)
            VStack(alignment: .leading, spacing: 5) {
                Text("Scan to transfer")
                    .font(.system(size: 13, weight: .semibold))
                Text(session.shortURL)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if session.uploads.isEmpty {
                    Text(session.receivedNames.isEmpty
                         ? "Scan with your phone camera"
                         : "Received \(session.receivedNames.count) files")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(session.uploads.suffix(2)) { u in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(u.name).font(.system(size: 9)).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text("\(Int(u.progress * 100))%").font(.system(size: 9)).foregroundStyle(.secondary)
                                }
                                ProgressView(value: u.progress).progressViewStyle(.linear)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                Button("Stop") { session.stop() }
                    .font(.system(size: 11))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - 设置页：文件互传

struct TransferSettings: View {
    @ObservedObject private var session = TransferSession.shared
    @ObservedObject private var castModel = AppModel.shared
    @State private var copied = false

    private var activeBinding: Binding<Bool> {
        Binding(
            get: { session.isActive },
            set: { on in on ? session.start() : session.stop() }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle("QR web transfer", isOn: activeBinding)
                if let err = session.lastError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
                if session.isActive, let url = session.url {
                    HStack(alignment: .top, spacing: 18) {
                        TransferQRCodeView(string: url.absoluteString, side: 190)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Scan with your phone camera")
                                .font(.headline)
                            Text(session.shortURL)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                            Text("On the same Wi-Fi, scan the QR code or open the URL in your phone browser. No app needed on the phone.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack {
                                Button("Copy link") {
                                    if let s = session.url?.absoluteString {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(s, forType: .string)
                                        copied = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                                    }
                                }
                                Text(copied ? "Copied" : "")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button("New link") {
                                    session.stop()
                                    session.start()
                                }
                            }
                            if !session.uploads.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(session.uploads) { u in
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack {
                                                Text(u.name).font(.caption).lineLimit(1)
                                                Spacer()
                                                Text("\(Int(u.progress * 100))%").font(.caption).foregroundStyle(.secondary)
                                            }
                                            ProgressView(value: u.progress).progressViewStyle(.linear)
                                        }
                                    }
                                }
                            }
                            if !session.receivedNames.isEmpty {
                                Text("Received \(session.receivedNames.count) files")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                }
                if !fixedWebURL.isEmpty {
                    LabeledContent("Fixed upload page") {
                        HStack(spacing: 8) {
                            Text(fixedWebURL)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(fixedWebURL, forType: .string)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            } header: {
                Text("QR web transfer")
            } footer: {
                Text("A one-time link valid for 15 minutes; the server stops after 15 minutes of inactivity. Files land in the shelf (Inbox folder) and can be pulled from the phone page. The fixed upload page (cast port /files) serves the same page without scanning.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("LocalSend file transfer", isOn: Binding(
                    get: { castModel.settings.localSendEnabled },
                    set: { castModel.setLocalSend($0) }))
                if castModel.localSendRunning {
                    LabeledContent("LocalSend port") {
                        Text(verbatim: String(castModel.localSendPort)).monospacedDigit()
                    }
                    if !castModel.addressText.isEmpty {
                        LabeledContent("Address") {
                            Text(castModel.addressText).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                }
            } header: {
                Text("LocalSend")
            } footer: {
                Text("LocalSend-compatible receiving (port 53317). Files land in the shelf inbox.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Transfer")
    }

    /// 固定网页上传地址（投屏端口 /files，无需扫码，与扫码页同一个页面）
    private var fixedWebURL: String {
        guard castModel.isRunning, castModel.castPort > 0 else { return "" }
        let host = castModel.addressText.split(separator: ":").first.map(String.init) ?? ""
        guard !host.isEmpty else { return "" }
        return "http://\(host):\(castModel.castPort)/files"
    }
}
