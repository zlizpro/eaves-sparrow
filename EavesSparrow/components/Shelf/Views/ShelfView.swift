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

/// 发送到设备 popover：勾选要发的文件 → 点设备；文件也可直接拖到设备行
struct ShelfSendPopover: View {
    @ObservedObject var castModel: AppModel
    @ObservedObject private var shelfVM = ShelfStateViewModel.shared
    @ObservedObject private var selectionModel = ShelfSelectionModel.shared
    @State private var checkedIDs: Set<UUID> = []
    @State private var didInitChecked = false
    @State private var dropTargeted = false

    private var fileItems: [ShelfItem] {
        shelfVM.items.filter { if case .file = $0.kind { return true } else { return false } }
    }
    private var checkedItems: [ShelfItem] {
        fileItems.filter { checkedIDs.contains($0.id) }
    }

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

            if !fileItems.isEmpty {
                Divider()
                HStack {
                    Text(L.t("要发送的文件（\(checkedIDs.count)/\(fileItems.count)）", "Files to send (\(checkedIDs.count)/\(fileItems.count))"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(checkedIDs.count == fileItems.count ? L.t("全不选", "None") : L.t("全选", "All")) {
                        if checkedIDs.count == fileItems.count { checkedIDs = [] }
                        else { checkedIDs = Set(fileItems.map { $0.id }) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(fileItems) { it in fileRow(it) }
                    }
                }
                .frame(maxHeight: 86)
            }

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
                        PopoverDeviceRow(device: d,
                                         count: checkedItems.count,
                                         enabled: !checkedItems.isEmpty,
                                         onSend: { send(to: d) },
                                         onDropFiles: { urls in
                                             castModel.sendFiles(urls, to: d, showMessagesWindow: false)
                                         })
                    }
                }
                .padding(.vertical, 8)
            }

            if let st = castModel.fileSendStatus {
                Divider()
                Text(st).font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 6)
            }

            Divider().padding(.top, 8)
            Text(checkedItems.isEmpty
                 ? L.t("先勾选要发送的文件；也可把文件直接拖到设备上发送", "Pick files above — or drop files straight onto a device to send")
                 : L.t("点设备发送勾选的文件；也可把文件直接拖到设备上发送", "Click a device to send the checked files — or drop files onto a device"))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .padding(12)
        .frame(width: 280)
        .onAppear {
            castModel.ensureLocalSendReady()
            if !didInitChecked { initChecked(); didInitChecked = true }
        }
    }

    private func initChecked() {
        let sel = selectionModel.selectedItems(in: shelfVM.items)
            .filter { if case .file = $0.kind { return true } else { return false } }
        if !sel.isEmpty {
            checkedIDs = Set(sel.map { $0.id })
        } else if fileItems.count == 1 {
            checkedIDs = [fileItems[0].id]
        } else {
            checkedIDs = []
        }
    }

    private func toggle(_ id: UUID) {
        if checkedIDs.contains(id) { checkedIDs.remove(id) } else { checkedIDs.insert(id) }
    }

    private func fileRow(_ it: ShelfItem) -> some View {
        let on = checkedIDs.contains(it.id)
        return Button {
            toggle(it.id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                Image(nsImage: it.icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 16, height: 16)
                Text(it.displayName)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor.opacity(0.10) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func send(to d: LSDevice) {
        let items = checkedItems
        guard !items.isEmpty else { return }
        ShelfSendCoordinator.shared.send(items: items, to: d)
    }
}

/// 设备行：点击发送勾选文件；把文件直接拖到这行 = 立刻发给这台设备
private struct PopoverDeviceRow: View {
    let device: LSDevice
    let count: Int
    let enabled: Bool
    let onSend: () -> Void
    let onDropFiles: ([URL]) -> Void
    @State private var targeted = false

    var body: some View {
        Button(action: onSend) {
            HStack(spacing: 8) {
                Image(systemName: "iphone").font(.system(size: 13))
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.alias).font(.system(size: 13, weight: .medium))
                    Text(verbatim: "\(device.ip):\(device.port)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if count > 0 {
                    Text("\(count)").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                Image(systemName: "paperplane.fill").font(.system(size: 12))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(targeted ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $targeted) { providers in
            Task { @MainActor in
                let urls = await ShelfSendCoordinator.loadFileURLs(from: providers)
                if !urls.isEmpty { onDropFiles(urls) }
            }
            return true
        }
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
    private let spacing: CGFloat = 6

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
                VStack(spacing: 4) {
                    toolbarRow
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if let st = castModel.fileSendStatus {
                        Text(st)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .padding(8)
            }
            .transaction { transaction in
                transaction.animation = vm.animation
            }
            .contentShape(Rectangle())
            .onTapGesture { selection.clear() }
    }

    /// 顶部工具栏：独立一行，不再压住文件卡片（顺序：接收 · 发送 · 互传 · 消息 · 清空）
    private var toolbarRow: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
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
                castModel.ensureLocalSendReady()
                showSendPopover.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L.t("发送", "Send")).font(.system(size: 11, weight: .medium))
                    if !castModel.localSendDevices.isEmpty {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                    }
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(sendDropTargeted ? Color.accentColor.opacity(0.5) : Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .help(L.t("发送文件到手机（LocalSend）· 点击选设备，或把文件拖到这里直接发",
                      "Send files via LocalSend · click to pick a device, or drop files here to send"))
            .popover(isPresented: $showSendPopover, arrowEdge: .bottom) {
                ShelfSendPopover(castModel: castModel)
            }
            .onDrop(of: [UTType.fileURL.identifier], isTargeted: $sendDropTargeted) { providers in
                handleSendDrop(providers)
            }
            Button {
                transfer.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: transfer.isActive ? "xmark.circle.fill" : "qrcode")
                        .font(.system(size: 11, weight: .semibold))
                    if !transfer.isActive {
                        Text(L.t("互传", "Transfer")).font(.system(size: 11, weight: .medium))
                    }
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .help(transfer.isActive ? L.t("停止互传", "Stop") : L.t("扫码互传", "Scan to transfer"))
            Button {
                MessageWindowController.shared.show()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L.t("消息", "Messages")).font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .help(L.t("消息 · 发文字/文件", "Messages · send text/files"))
            Button {
                selection.clear()
                tvm.removeAll()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L.t("清空", "Clear")).font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.white.opacity(tvm.isEmpty ? 0.35 : 0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .disabled(tvm.isEmpty)
            .help(L.t("清空文件架暂存（不删除原文件）", "Clear all shelf items (original files are kept)"))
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
