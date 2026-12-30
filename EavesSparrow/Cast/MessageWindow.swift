import SwiftUI
import AppKit
import CoreImage

private func eavesAdaptive(dark: NSColor, light: NSColor) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
    })
}


/// A message received via LocalSend ("message" = text/* file with `preview`) or the web page.
struct ReceivedMessage: Identifiable, Codable, Equatable {
    let id: UUID
    let from: String
    let text: String
    let source: String          // "localsend" | "web" | "localsend-sent"
    var outgoing: Bool? = nil
    let at: Date
    var kind: String? = nil        // nil / "text" → text message; "file" → file transfer entry
    var filePath: String? = nil
    var fileSize: Int64? = nil
}

private enum MessageTheme {
    static let bgTop = eavesAdaptive(dark: NSColor(calibratedRed: 0.105, green: 0.120, blue: 0.155, alpha: 1),
                                     light: NSColor(calibratedRed: 0.975, green: 0.980, blue: 0.992, alpha: 1))
    static let bgBottom = eavesAdaptive(dark: NSColor(calibratedRed: 0.060, green: 0.068, blue: 0.088, alpha: 1),
                                        light: NSColor(calibratedRed: 0.905, green: 0.922, blue: 0.948, alpha: 1))
    static let surface = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.055),
                                       light: NSColor(calibratedWhite: 0.0, alpha: 0.045))
    static let surfaceStrong = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.085),
                                             light: NSColor(calibratedWhite: 0.0, alpha: 0.075))
    static let stroke = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.09),
                                      light: NSColor(calibratedWhite: 0.0, alpha: 0.09))
    static let text = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.94),
                                    light: NSColor(calibratedWhite: 0.12, alpha: 0.92))
    static let secondary = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.58),
                                         light: NSColor(calibratedWhite: 0.25, alpha: 0.62))
    static let tertiary = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.36),
                                        light: NSColor(calibratedWhite: 0.35, alpha: 0.45))
    static let ok = Color(red: 0.35, green: 0.86, blue: 0.58)
}

// MARK: - Message list window (檐雀 · 消息)

struct MessageListView: View {
    @ObservedObject var model: AppModel
    @State private var draft = ""
    @State private var selectedDeviceID: String?
    @State private var sendError: String?
    @State private var showWebUpload = false
    @State private var webCopied = false

    private var fixedWebURL: String {
        guard model.isRunning, model.castPort > 0 else { return "" }
        let host = model.addressText.split(separator: ":").first.map(String.init) ?? ""
        guard !host.isEmpty else { return "" }
        return "http://\(host):\(model.castPort)/files"
    }
    @FocusState private var inputFocused: Bool

    private var devices: [LSDevice] { model.localSendDevices }
    private var selectedDevice: LSDevice? {
        if let id = selectedDeviceID, let d = devices.first(where: { $0.id == id }) { return d }
        return devices.first
    }
    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !trimmedDraft.isEmpty && selectedDevice != nil }

    private func send() {
        let t = trimmedDraft
        guard !t.isEmpty, let d = selectedDevice else { return }
        sendError = nil
        draft = ""
        model.sendMessage(t, to: d) { ok, err in
            if !ok {
                sendError = err.isEmpty ? L.t("发送失败", "Send failed") : err
                if draft.isEmpty { draft = t }
            }
        }
    }

    private func pickFiles() {
        guard let d = selectedDevice else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = L.t("发送", "Send")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            model.sendFiles(panel.urls, to: d)
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [MessageTheme.bgTop, MessageTheme.bgBottom],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                deviceBar
                Divider().overlay(MessageTheme.stroke)
                    .padding(.top, 12)
                content
                composer
            }
        }
        .frame(minWidth: 400, minHeight: 500)
        .onAppear {
            model.refreshLocalSendDevices()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { inputFocused = true }
        }
        .sheet(isPresented: $showWebUpload) {
            WebUploadSheet(urlString: fixedWebURL, isReceiverRunning: model.isRunning, onStart: { model.start() }, copied: $webCopied)
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor.opacity(0.95), Color.accentColor.opacity(0.62)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)
            .shadow(color: Color.accentColor.opacity(0.35), radius: 10, y: 4)

            VStack(alignment: .leading, spacing: 2) {
                Text(L.t("消息", "Messages"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(MessageTheme.text)
                Text(L.t("LocalSend · 局域网互传", "LocalSend · LAN transfer"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(MessageTheme.secondary)
            }
            Spacer()
            if !model.messages.isEmpty {
                Text(L.t("\(model.messages.count) 条", "\(model.messages.count) total"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MessageTheme.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(MessageTheme.surface))
                    .overlay(Capsule().stroke(MessageTheme.stroke, lineWidth: 0.5))
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { model.clearMessages() }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MessageTheme.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(MessageTheme.surface))
                        .overlay(Circle().stroke(MessageTheme.stroke, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help(L.t("清空消息", "Clear messages"))
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 30)
        .padding(.bottom, 14)
    }

    // MARK: device bar

    private var deviceBar: some View {
        HStack(spacing: 8) {
            if devices.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(L.t("未发现设备，请打开手机 LocalSend 并保持同一 Wi-Fi",
                             "No devices — open LocalSend on your phone on the same Wi-Fi"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(MessageTheme.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
            } else {
                Menu {
                    ForEach(devices) { d in
                        Button {
                            selectedDeviceID = d.id
                        } label: {
                            if d.id == selectedDevice?.id {
                                Label("\(d.alias) · \(d.ip)", systemImage: "checkmark")
                            } else {
                                Text("\(d.alias) · \(d.ip)")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle().fill(MessageTheme.ok).frame(width: 6, height: 6)
                        Image(systemName: "iphone")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(MessageTheme.secondary)
                        Text(selectedDevice?.alias ?? L.t("选择设备", "Choose device"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(MessageTheme.text)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(MessageTheme.tertiary)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Capsule().fill(MessageTheme.surface))
                    .overlay(Capsule().stroke(MessageTheme.stroke, lineWidth: 0.5))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L.t("选择发送设备", "Choose destination device"))

                Text(selectedDevice?.ip ?? "")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(MessageTheme.tertiary)
                    .lineLimit(1)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
            }

            Button {
                model.refreshLocalSendDevices()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MessageTheme.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(MessageTheme.surface))
                    .overlay(Circle().stroke(MessageTheme.stroke, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L.t("刷新设备", "Refresh devices"))
        }
        .padding(.horizontal, 18)
    }

    // MARK: content

    @ViewBuilder
    private var content: some View {
        if model.messages.isEmpty {
            VStack(spacing: 14) {
                Spacer(minLength: 16)
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [Color.accentColor.opacity(0.28), MessageTheme.surface],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 82, height: 82)
                        .overlay(Circle().stroke(Color.accentColor.opacity(0.25), lineWidth: 0.7))
                    Image(systemName: "text.bubble.fill")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(Color.accentColor.opacity(0.95))
                }
                .shadow(color: Color.accentColor.opacity(0.22), radius: 22, y: 8)

                VStack(spacing: 6) {
                    Text(L.t("还没有收到消息", "No messages yet"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MessageTheme.text)
                    Text(L.t("用手机 LocalSend 发文字消息\n或在网页上传页「发消息到电脑」",
                             "Send a message from LocalSend\nor use the web upload page"))
                        .font(.system(size: 12))
                        .foregroundStyle(MessageTheme.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
                HStack(spacing: 8) {
                    hintChip(icon: "iphone", text: "LocalSend")
                    hintChip(icon: "safari", text: L.t("网页上传页", "Web upload page"))
                }
                Spacer(minLength: 16)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(model.messages) { m in
                            MessageRow(message: m).id(m.id)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
                .onAppear { scrollToBottom(proxy, animated: false) }
                .onChange(of: model.messages.last?.id) { _ in scrollToBottom(proxy) }
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard let last = model.messages.last?.id else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(last, anchor: .bottom) }
        } else {
            DispatchQueue.main.async { proxy.scrollTo(last, anchor: .bottom) }
        }
    }

    private func hintChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(MessageTheme.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(MessageTheme.surface))
        .overlay(Capsule().stroke(MessageTheme.stroke, lineWidth: 0.5))
    }

    // MARK: composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    TextField(L.t("输入消息…", "Type a message…"), text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .foregroundStyle(MessageTheme.text)
                        .focused($inputFocused)
                        .onSubmit { send() }
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.18)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(inputFocused ? Color.accentColor.opacity(0.55) : MessageTheme.stroke, lineWidth: 0.8))

                    Button {
                        send()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 12, weight: .bold))
                            Text(L.t("发送", "Send"))
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(
                            Capsule().fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.78)],
                                                          startPoint: .top, endPoint: .bottom))
                        )
                        .opacity(canSend ? 1 : 0.38)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help(L.t("发送消息（↩）", "Send message (↩)"))
                }

                HStack(spacing: 8) {
                    Button {
                        pickFiles()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "paperclip")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(L.t("发送文件", "Send files"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(selectedDevice == nil ? MessageTheme.tertiary : MessageTheme.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(Capsule().fill(MessageTheme.surface))
                        .overlay(Capsule().stroke(MessageTheme.stroke, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedDevice == nil)
                    .help(L.t("选择一个或多个文件发送到所选设备", "Choose files to send"))

                    Button {
                        showWebUpload = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "qrcode")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(L.t("网页上传", "Web upload"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(MessageTheme.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(Capsule().fill(MessageTheme.surface))
                        .overlay(Capsule().stroke(MessageTheme.stroke, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help(L.t("用手机网页上传文件或发消息到这台 Mac", "Upload files or send messages from a phone browser"))

                    if let st = model.fileSendStatus, !st.isEmpty {
                        Text(st)
                            .font(.system(size: 11))
                            .foregroundStyle(st.contains("失败") || st.contains("off") ? .orange : MessageTheme.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    if let e = sendError, !e.isEmpty {
                        Label(e, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    } else if let d = selectedDevice {
                        Text(L.t("发送到 \(d.alias)", "to \(d.alias)"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(MessageTheme.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(MessageTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(MessageTheme.stroke, lineWidth: 0.6))
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }
}

private struct WebUploadSheet: View {
    let urlString: String
    let isReceiverRunning: Bool
    let onStart: () -> Void
    @Binding var copied: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            EavesWindowBackground()
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(LinearGradient(colors: [Color.accentColor, Color.purple.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: "safari.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    }
                    .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L.t("网页上传", "Web Upload")).font(.system(size: 15, weight: .semibold)).foregroundStyle(EavesTheme.text)
                        Text(L.t("手机浏览器扫一扫，上传文件或发消息到这台 Mac", "Scan with a phone browser to upload files or send messages"))
                            .font(.system(size: 10.5)).foregroundStyle(EavesTheme.subtext)
                    }
                    Spacer()
                }
                if urlString.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "wifi.exclamationmark").font(.system(size: 28)).foregroundStyle(EavesTheme.subtext)
                        Text(L.t("投屏接收服务未运行，网页上传页暂不可用。", "Cast receiver is not running; the web upload page is unavailable."))
                            .font(.system(size: 12.5)).foregroundStyle(EavesTheme.subtext)
                            .multilineTextAlignment(.center)
                        Button(L.t("开启投屏接收", "Start cast receiver")) { onStart() }
                            .buttonStyle(EavesPrimaryButtonStyle(compact: true))
                    }
                    .frame(maxWidth: .infinity).eavesCard(padding: 18)
                } else {
                    VStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white)
                            if let img = Self.qrImage(urlString, side: 176) {
                                Image(nsImage: img).interpolation(.none).resizable().frame(width: 164, height: 164)
                            }
                        }
                        .frame(width: 184, height: 184)
                        Text(urlString)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(EavesTheme.text)
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 8) {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(urlString, forType: .string)
                                copied = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                            } label: {
                                Label(copied ? L.t("已复制 ✓", "Copied ✓") : L.t("复制链接", "Copy link"), systemImage: "doc.on.doc")
                            }
                            .buttonStyle(EavesSecondaryButtonStyle(compact: true))
                            Button {
                                if let url = URL(string: urlString) { NSWorkspace.shared.open(url) }
                            } label: {
                                Label(L.t("在浏览器打开", "Open"), systemImage: "arrow.up.right.square")
                            }
                            .buttonStyle(EavesPrimaryButtonStyle(compact: true))
                        }
                    }
                    .frame(maxWidth: .infinity).eavesCard(padding: 16)
                }
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    Button(L.t("完成", "Done")) { dismiss() }
                        .buttonStyle(EavesSecondaryButtonStyle(compact: true))
                }
            }
            .padding(.top, 30).padding(.horizontal, 20).padding(.bottom, 16)
        }
        .frame(width: 380, height: 470)
    }

    private static func qrImage(_ string: String, side: CGFloat) -> NSImage? {
        guard let data = string.data(using: .utf8), let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = filter.outputImage else { return nil }
        let extent = out.extent
        let scale = max(1, side / max(extent.width, extent.height))
        let scaled = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: side, height: side))
    }
}

struct MessageRow: View {
    let message: ReceivedMessage
    @State private var copied = false

    private var isOutgoing: Bool { message.outgoing == true }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if isOutgoing { Spacer(minLength: 44) }
            if !isOutgoing { avatar }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(message.from)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(MessageTheme.secondary)
                    Spacer(minLength: 8)
                    Text(Self.timeFormatter.string(from: message.at))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(MessageTheme.tertiary)
                }
                if message.kind == "file", let path = message.filePath {
                    fileRow(path: path, size: message.fileSize ?? 0)
                } else {
                    Text(message.text)
                        .font(.system(size: 13))
                        .foregroundStyle(MessageTheme.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer(minLength: 4)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.text, forType: .string)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(copied ? L.t("已复制", "Copied") : L.t("复制", "Copy"))
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(copied ? MessageTheme.ok : MessageTheme.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isOutgoing
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.30), Color.accentColor.opacity(0.18)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(MessageTheme.surfaceStrong))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isOutgoing ? Color.accentColor.opacity(0.42) : MessageTheme.stroke, lineWidth: 0.6)
            )
            if isOutgoing { avatar }
            if !isOutgoing { Spacer(minLength: 44) }
        }
    }

    private var avatar: some View {
        ZStack {
            Circle()
                .fill(isOutgoing ? Color.accentColor.opacity(0.9) : MessageTheme.surfaceStrong)
            Image(systemName: isOutgoing ? "paperplane.fill" : "person.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isOutgoing ? Color.white : MessageTheme.secondary)
        }
        .frame(width: 26, height: 26)
        .overlay(Circle().stroke(MessageTheme.stroke, lineWidth: 0.5))
        .padding(.top, 2)
    }

    @ViewBuilder
    private func fileRow(path: String, size: Int64) -> some View {
        let url = URL(fileURLWithPath: path)
        let exists = FileManager.default.fileExists(atPath: path)
        HStack(spacing: 9) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MessageTheme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(Self.fileSizeText(size) + (exists ? "" : L.t(" · 文件已不在", " · missing")))
                    .font(.system(size: 10.5))
                    .foregroundStyle(exists ? MessageTheme.secondary : Color.orange)
            }
            Spacer(minLength: 4)
            if exists {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MessageTheme.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(MessageTheme.surface))
                }
                .buttonStyle(.plain)
                .help(L.t("打开", "Open"))
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MessageTheme.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(MessageTheme.surface))
                }
                .buttonStyle(.plain)
                .help(L.t("在访达中显示", "Reveal in Finder"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func fileSizeText(_ n: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: n)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

final class MessageWindowController {
    static let shared = MessageWindowController()
    private var window: NSWindow?
    private init() {}

    func show() {
        if window == nil {
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 580),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered, defer: false)
            win.title = AppIdentity.name + " · " + L.t("消息", "Messages")
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = true
            win.backgroundColor = NSColor.windowBackgroundColor
            win.isOpaque = true
            win.isReleasedWhenClosed = false
            win.minSize = NSSize(width: 400, height: 500)
            win.contentViewController = NSHostingController(rootView: MessageListView(model: AppModel.shared))
            win.setContentSize(NSSize(width: 420, height: 580))
            win.center()
            window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
        Log.shared.info("messages window shown")
    }

    func hide() {
        window?.orderOut(nil)
    }
}


// MARK: - Shared dark window theme
import AppKit
import SwiftUI

/// 檐雀统一的深色悬浮界面风格：消息窗、直播管理、搜索歌词、果多登录、设置中心共用。
enum EavesTheme {
    static let bgTop = eavesAdaptive(dark: NSColor(calibratedRed: 0.105, green: 0.118, blue: 0.148, alpha: 1),
                                     light: NSColor(calibratedRed: 0.975, green: 0.980, blue: 0.992, alpha: 1))
    static let bgBottom = eavesAdaptive(dark: NSColor(calibratedRed: 0.062, green: 0.070, blue: 0.088, alpha: 1),
                                        light: NSColor(calibratedRed: 0.905, green: 0.922, blue: 0.948, alpha: 1))
    static let surface = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.06),
                                       light: NSColor(calibratedWhite: 0.0, alpha: 0.045))
    static let surfaceStrong = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.095),
                                             light: NSColor(calibratedWhite: 0.0, alpha: 0.075))
    static let stroke = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.09),
                                      light: NSColor(calibratedWhite: 0.0, alpha: 0.09))
    static let text = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.94),
                                    light: NSColor(calibratedWhite: 0.12, alpha: 0.92))
    static let subtext = eavesAdaptive(dark: NSColor(calibratedWhite: 1.0, alpha: 0.56),
                                       light: NSColor(calibratedWhite: 0.25, alpha: 0.60))
    static let cardRadius: CGFloat = 14
}

struct EavesWindowBackground: View {
    var body: some View {
        LinearGradient(colors: [EavesTheme.bgTop, EavesTheme.bgBottom], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

extension View {
    /// 统一卡片底板
    func eavesCard(padding: CGFloat = 14, radius: CGFloat = EavesTheme.cardRadius) -> some View {
        self.padding(padding)
            .background(EavesTheme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(EavesTheme.stroke, lineWidth: 1))
    }
}

struct EavesPrimaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 12 : 16)
            .frame(minHeight: compact ? 30 : 34)
            .background(
                LinearGradient(colors: [Color.accentColor.opacity(configuration.isPressed ? 0.78 : 1),
                                        Color.accentColor.opacity(configuration.isPressed ? 0.62 : 0.82)],
                               startPoint: .top, endPoint: .bottom),
                in: Capsule()
            )
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}

struct EavesSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundStyle(EavesTheme.text)
            .padding(.horizontal, compact ? 11 : 14)
            .frame(minHeight: compact ? 30 : 34)
            .background(EavesTheme.surfaceStrong.opacity(configuration.isPressed ? 1.4 : 1), in: Capsule())
            .overlay(Capsule().stroke(EavesTheme.stroke, lineWidth: 1))
    }
}

@MainActor
enum EavesWindowChrome {
    /// 统一独立窗口：全尺寸内容 + 隐藏标题栏 + 深色外观
    static func style(_ w: NSWindow, title: String) {
        w.title = title
        w.styleMask.insert(.fullSizeContentView)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.backgroundColor = NSColor.windowBackgroundColor
        w.isOpaque = true
    }
}


/// 应用内主题：跟随系统 / 浅色 / 深色
@MainActor
enum AppTheme {
    static func apply(_ raw: String) {
        switch raw {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
