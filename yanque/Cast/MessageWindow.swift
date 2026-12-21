import SwiftUI
import AppKit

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

// MARK: - Message list window (幕投 · 消息)

struct MessageListView: View {
    @ObservedObject var model: AppModel
    @State private var draft = ""
    @State private var selectedDeviceID: String?
    @State private var sendError: String?

    private var devices: [LSDevice] { model.localSendDevices }
    private var selectedDevice: LSDevice? {
        if let id = selectedDeviceID, let d = devices.first(where: { $0.id == id }) { return d }
        return devices.first
    }

    private func send() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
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
        VStack(spacing: 0) {
            if model.messages.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 38, weight: .regular))
                        .foregroundStyle(.secondary)
                    Text(L.t("还没有收到消息", "No messages yet"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(L.t("用手机 LocalSend 发文字消息，或在网页上传页「发消息到电脑」",
                             "Send a text message from LocalSend, or use the web upload page"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(model.messages.reversed()) { m in
                            MessageRow(message: m)
                        }
                    }
                    .padding(14)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if devices.isEmpty {
                        Text(L.t("未发现 LocalSend 设备（手机 App 需开着，同一 Wi-Fi）",
                                 "No LocalSend devices found (open the app on the phone, same Wi-Fi)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L.t("刷新", "Refresh")) { model.refreshLocalSendDevices() }
                            .controlSize(.small)
                    } else {
                        Picker(L.t("发送到", "To"), selection: Binding(
                            get: { selectedDevice?.id ?? "" },
                            set: { selectedDeviceID = $0 })) {
                            ForEach(devices) { d in
                                Text("\(d.alias) · \(d.ip)").tag(d.id)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 220)
                        Button(L.t("刷新", "Refresh")) { model.refreshLocalSendDevices() }
                            .controlSize(.small)
                    }
                }
                HStack(spacing: 6) {
                    TextField(L.t("输入消息…", "Type a message…"), text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { send() }
                    Button(L.t("发送", "Send")) { send() }
                        .buttonStyle(.borderedProminent)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedDevice == nil)
                }
                HStack(spacing: 6) {
                    Button(L.t("发送文件…", "Send files…")) { pickFiles() }
                        .disabled(selectedDevice == nil)
                    if let st = model.fileSendStatus, !st.isEmpty {
                        Text(st).font(.caption)
                            .foregroundStyle(st.contains("失败") || st.contains("off") ? .orange : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                if let e = sendError, !e.isEmpty {
                    Text(e).font(.caption).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            HStack {
                Text(L.t("\(model.messages.count) 条消息", "\(model.messages.count) message(s)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L.t("清空", "Clear")) { model.clearMessages() }
                    .controlSize(.small)
                    .disabled(model.messages.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 360)
        .frame(minHeight: 220)
        .onAppear { model.refreshLocalSendDevices() }
    }
}

struct MessageRow: View {
    let message: ReceivedMessage
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(message.from)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(Self.timeFormatter.string(from: message.at))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if message.kind == "file", let path = message.filePath {
                fileRow(path: path, size: message.fileSize ?? 0)
            } else {
                Text(message.text)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(copied ? L.t("已复制 ✓", "Copied ✓") : L.t("复制", "Copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message.text, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copied = false
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(message.outgoing == true ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06)))
    }

    @ViewBuilder
    private func fileRow(path: String, size: Int64) -> some View {
        let url = URL(fileURLWithPath: path)
        let exists = FileManager.default.fileExists(atPath: path)
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(Self.fileSizeText(size) + (exists ? "" : L.t(" · 文件已不在", " · missing")))
                    .font(.system(size: 11))
                    .foregroundStyle(exists ? Color.secondary : Color.orange)
            }
            Spacer(minLength: 4)
            if exists {
                Button(L.t("打开", "Open")) { NSWorkspace.shared.open(url) }
                    .controlSize(.small)
                Button(L.t("访达", "Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .controlSize(.small)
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
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable],
                               backing: .buffered, defer: false)
            win.title = AppIdentity.name + " · " + L.t("消息", "Messages")
            win.isReleasedWhenClosed = false
            win.backgroundColor = .windowBackgroundColor
            win.contentViewController = NSHostingController(rootView: MessageListView(model: AppModel.shared))
            win.setContentSize(NSSize(width: 360, height: 420))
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
