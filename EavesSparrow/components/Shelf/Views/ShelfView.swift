//
//  ShelfItemView.swift
//  eavesparrow
//
//  Created by Alexander on 2025-09-24.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 文件架 → LocalSend 快捷发送：把架上条目转成真实文件 URL，交给 AppModel.sendFiles。
@MainActor
final class ShelfSendCoordinator {
    static let shared = ShelfSendCoordinator()

    func fileURLs(from items: [ShelfItem]) -> [URL] {
        var out: [URL] = []
        for it in items {
            if case .file = it.kind, let u = ShelfStateViewModel.shared.resolveAndUpdateBookmark(for: it) {
                out.append(u)
            }
        }
        return out
    }

    func send(items: [ShelfItem], to device: LSDevice) {
        let urls = fileURLs(from: items)
        guard !urls.isEmpty else {
            Notifier.notify(title: AppIdentity.name,
                            body: L.t("没有可发送的文件（文字 / 链接请用消息窗口发送）",
                                      "No files to send (use Messages for text/links)"),
                            target: .messages)
            return
        }
        AppModel.shared.sendFiles(urls, to: device, showMessagesWindow: false)
    }

    /// 鼠标快捷发送（条目右上角 ↑ 按钮 / 拖到发送按钮）：只有一台设备时直接发，多台弹菜单
    func quickSend(items: [ShelfItem], from view: NSView?) {
        AppModel.shared.ensureLocalSendReady()
        let devices = AppModel.shared.localSendDevices
        guard !devices.isEmpty else {
            Notifier.notify(title: AppIdentity.name,
                            body: L.t("未发现 LocalSend 设备：手机与 Mac 连同一 Wi‑Fi 并在手机上打开 LocalSend",
                                      "No LocalSend device found — use the same Wi‑Fi and open LocalSend on your phone"),
                            target: .messages)
            return
        }
        if devices.count == 1 {
            send(items: items, to: devices[0])
            return
        }
        guard let view = view else { send(items: items, to: devices[0]); return }
        let menu = NSMenu()
        let target = ShelfSendMenuTarget(items: items)
        for d in devices {
            let mi = NSMenuItem(title: d.alias, action: #selector(ShelfSendMenuTarget.handle(_:)), keyEquivalent: "")
            mi.target = target
            mi.representedObject = d
            menu.addItem(mi)
        }
        menu.retainActionTarget(target)
        let hold = NotchHoldMenuDelegate()
        menu.delegate = hold
        menu.retainActionTarget(hold)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height), in: view)
    }
}

/// NSMenu 打开期间阻止刘海收起（NSMenu 是独立窗口，鼠标移进菜单会让刘海判定"离开"而关掉）
final class NotchHoldMenuDelegate: NSObject, NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        MainActor.assumeIsolated { SharingStateManager.shared.beginInteraction() }
    }
    func menuDidClose(_ menu: NSMenu) {
        MainActor.assumeIsolated { SharingStateManager.shared.endInteraction() }
    }
}

final class ShelfSendMenuTarget: NSObject {
    let items: [ShelfItem]
    init(items: [ShelfItem]) { self.items = items }
    @objc func handle(_ sender: NSMenuItem) {
        guard let dev = sender.representedObject as? LSDevice else { return }
        MainActor.assumeIsolated { ShelfSendCoordinator.shared.send(items: items, to: dev) }
    }
}

/// 发送到设备 popover：设备列表 + 进度/结果 + 拖到这里发送
struct ShelfSendPopover: View {
    @ObservedObject var castModel: AppModel
    /// 触发发送时取文件：优先当前选中，否则架上全部
    let urlsToSend: () -> [URL]
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L.t("发送到设备", "Send to device"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    castModel.ensureLocalSendReady()
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(L.t("重新搜索设备", "Search again"))
            }
            .padding(.bottom, 8)

            Divider()

            if castModel.localSendDevices.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(L.t("正在搜索 LocalSend 设备…", "Looking for LocalSend devices…"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Text(L.t("手机与 Mac 连同一 Wi‑Fi，并在手机上打开 LocalSend", "Same Wi‑Fi, and open LocalSend on your phone"))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
            } else {
                VStack(spacing: 4) {
                    ForEach(castModel.localSendDevices) { d in
                        Button {
                            send(to: d)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "iphone").font(.system(size: 13))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(d.alias).font(.system(size: 13, weight: .medium))
                                    Text(verbatim: "\(d.ip):\(d.port)").font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "paperplane.fill").font(.system(size: 12))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 8)
            }

            if let st = castModel.fileSendStatus {
                Divider()
                Text(st).font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 6)
            }

            Divider().padding(.top, 8)
            Text(L.t("点击设备发送选中 / 架上全部文件；也可把文件拖到发送按钮", "Click a device to send selected/all files, or drop files onto the Send button"))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .padding(12)
        .frame(width: 260)
        .background(dropTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
        .onAppear { castModel.ensureLocalSendReady() }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted) { providers in
            Task { @MainActor in
                let urls = await ShelfSendCoordinator.loadFileURLs(from: providers)
                guard !urls.isEmpty else { return }
                if let d = castModel.localSendDevices.first {
                    castModel.sendFiles(urls, to: d, showMessagesWindow: false)
                }
            }
            return true
        }
    }

    private func send(to d: LSDevice) {
        let urls = urlsToSend()
        guard !urls.isEmpty else {
            Notifier.notify(title: AppIdentity.name,
                            body: L.t("没有可发送的文件", "No files to send"), target: .messages)
            return
        }
        castModel.sendFiles(urls, to: d, showMessagesWindow: false)
    }
}

extension ShelfSendCoordinator {
    static func loadFileURLs(from providers: [NSItemProvider]) async -> [URL] {
        var out: [URL] = []
        for p in providers {
            let u: URL? = await withCheckedContinuation { cont in
                p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let d = item as? Data, let s = String(data: d, encoding: .utf8), let url = URL(string: s) {
                        cont.resume(returning: url)
                    } else if let s = item as? String, let url = URL(string: s) {
                        cont.resume(returning: url)
                    } else if let url = item as? URL {
                        cont.resume(returning: url)
                    } else if let url = item as? NSURL {
                        cont.resume(returning: url as URL)
                    } else {
                        cont.resume(returning: nil)
                    }
                }
            }
            if let u = u { out.append(u) }
        }
        return out
    }
}

struct ShelfView: View {
    @EnvironmentObject var vm: EavesSparrowViewModel
    @StateObject var tvm = ShelfStateViewModel.shared
    @StateObject var selection = ShelfSelectionModel.shared
    @StateObject private var quickLookService = QuickLookService()
    @ObservedObject private var transfer = TransferSession.shared
    @ObservedObject private var castModel = AppModel.shared
    @State private var showSendPopover = false
    @State private var sendDropTargeted = false
    @State private var sendPopoverHolding = false
    private let spacing: CGFloat = 8

    var body: some View {
        HStack(spacing: 12) {
            FileShareView()
                .aspectRatio(1, contentMode: .fit)
                .environmentObject(vm)
            panel
                .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
                    handleDrop(providers: providers)
                }
        }
        // Bind Quick Look to shelf selection
        .onChange(of: selection.selectedIDs) {
            updateQuickLookSelection()
        }
        .onChange(of: showSendPopover) { _, open in
            if open && !sendPopoverHolding {
                sendPopoverHolding = true
                SharingStateManager.shared.beginInteraction()
            } else if !open && sendPopoverHolding {
                sendPopoverHolding = false
                SharingStateManager.shared.endInteraction()
            }
        }
        .onDisappear {
            if sendPopoverHolding {
                sendPopoverHolding = false
                SharingStateManager.shared.endInteraction()
            }
        }
        .quickLookPresenter(using: quickLookService)
    }
    
    /// 当前要发送的文件：有选中且选中里有文件 → 选中；否则架上全部文件
    private func urlsToSendNow() -> [URL] {
        let selected = selection.selectedItems(in: tvm.items)
        let selFiles = ShelfSendCoordinator.shared.fileURLs(from: selected)
        if !selFiles.isEmpty { return selFiles }
        return ShelfSendCoordinator.shared.fileURLs(from: tvm.items)
    }

    private func handleSendDrop(_ providers: [NSItemProvider]) -> Bool {
        castModel.ensureLocalSendReady()
        Task { @MainActor in
            let urls = await ShelfSendCoordinator.loadFileURLs(from: providers)
            guard !urls.isEmpty else { return }
            let devices = castModel.localSendDevices
            guard let d = devices.first else {
                Notifier.notify(title: AppIdentity.name,
                                body: L.t("未发现 LocalSend 设备：手机与 Mac 连同一 Wi‑Fi 并在手机上打开 LocalSend",
                                          "No LocalSend device found — use the same Wi‑Fi and open LocalSend on your phone"),
                                target: .messages)
                return
            }
            castModel.sendFiles(urls, to: d, showMessagesWindow: false)
        }
        return true
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !selection.isDragging else { return false }
        vm.dropEvent = true
        ShelfStateViewModel.shared.load(providers)
        return true
    }
    
    private func updateQuickLookSelection() {
        guard quickLookService.isQuickLookOpen && !selection.selectedIDs.isEmpty else { return }
        
        let selectedItems = selection.selectedItems(in: tvm.items)
        let urls: [URL] = selectedItems.compactMap { item in
            if let fileURL = item.fileURL {
                return fileURL
            }
            if case .link(let url) = item.kind {
                return url
            }
            return nil
        }
        
        if !urls.isEmpty {
            quickLookService.updateSelection(urls: urls)
        }
    }

    var panel: some View {
        RoundedRectangle(cornerRadius: 16)
            .stroke(
                vm.dragDetectorTargeting
                    ? Color.accentColor.opacity(0.9)
                    : Color.white.opacity(0.1),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10])
            )
            .overlay {
                content
                    .padding()
            }
            .transaction { transaction in
                transaction.animation = vm.animation
            }
            .contentShape(Rectangle())
            .onTapGesture { selection.clear() }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    Button {
                        castModel.ensureLocalSendReady()
                        showSendPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text(L.t("发送", "Send")).font(.system(size: 11, weight: .medium))
                            if !castModel.localSendDevices.isEmpty {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(sendDropTargeted ? Color.accentColor.opacity(0.5) : Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                    .help(L.t("发送文件到手机（LocalSend）· 点击选设备，或把文件拖到这里",
                              "Send files via LocalSend · click to pick a device, or drop files here"))
                    .popover(isPresented: $showSendPopover, arrowEdge: .bottom) {
                        ShelfSendPopover(castModel: castModel, urlsToSend: { urlsToSendNow() })
                    }
                    .onDrop(of: [UTType.fileURL.identifier], isTargeted: $sendDropTargeted) { providers in
                        handleSendDrop(providers)
                    }
                    Button {
                        castModel.setLocalSend(!castModel.settings.localSendEnabled)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text(L.t("接收", "Receive")).font(.system(size: 11, weight: .medium))
                            Circle()
                                .fill(castModel.settings.localSendEnabled ? Color.green : Color.gray)
                                .frame(width: 6, height: 6)
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                    .help(L.t("接收手机发来的文件（LocalSend · 端口 53317）",
                              "Receive files from phones (LocalSend · port 53317)"))
                    Button {
                        transfer.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: transfer.isActive ? "xmark.circle.fill" : "qrcode")
                                .font(.system(size: 11, weight: .semibold))
                            if !transfer.isActive {
                                Text("Transfer").font(.system(size: 11, weight: .medium))
                            }
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                    .help(transfer.isActive ? "Stop" : "Scan to transfer")
                    Button {
                        MessageWindowController.shared.show()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bubble.left.and.bubble.right.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Messages").font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                    .help("Messages · send files")
                }
                .padding(8)
            }
            .overlay(alignment: .bottom) {
                if let st = castModel.fileSendStatus {
                    Text(st)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .padding(.bottom, 10)
                        .transition(.opacity)
                }
            }
    }

    var content: some View {
        Group {
            if transfer.isActive {
                TransferPanelView()
            } else if tvm.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down")
                        .symbolVariant(.fill)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white, .gray)
                        .imageScale(.large)
                    
                    Text("Drop files here")
                        .foregroundStyle(.gray)
                        .font(.system(.title3, design: .rounded))
                        .fontWeight(.medium)
                }
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: spacing) {
                        ForEach(tvm.items) { item in
                            ShelfItemView(item: item)
                                .environmentObject(quickLookService)
                        }
                    }
                }
                .padding(-spacing)
                .scrollIndicators(.never)
                .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
                    handleDrop(providers: providers)
                }
            }
        }
        .onAppear {
            ShelfStateViewModel.shared.cleanupInvalidItems()
        }
    }
}
