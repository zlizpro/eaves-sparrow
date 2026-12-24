//
//  GuoDuoLoginWindow.swift
//  eavesparrow
//
//  果多账号扫码登录窗口：显示 lvguo-core `login.qr.start` 返回的二维码，
//  每 2 秒 poll；手机果多「扫一扫」确认登录后自动关闭。
//

import SwiftUI
import AppKit

@MainActor
final class GuoDuoLoginController: ObservableObject {
    static let shared = GuoDuoLoginController()
    @Published var qrImage: NSImage?
    @Published var statusText = L.t("正在获取二维码…", "Requesting QR code…")
    @Published var loggedIn = false
    @Published var accountName = ""
    @Published var loading = false

    private var token = ""
    private var timer: Timer?
    private var window: NSWindow?
    private let model = AppModel.shared

    func show() {
        ensureWindow()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        start()
    }

    private func ensureWindow() {
        guard window == nil else { return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 400),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L.t("果多账号", "GuoDuo account")
        w.isReleasedWhenClosed = false
        w.center()
        w.contentView = NSHostingView(rootView: GuoDuoLoginView(controller: self))
        window = w
    }

    private func start() {
        timer?.invalidate()
        timer = nil
        loggedIn = !model.guoduoAccountName.isEmpty
        accountName = model.guoduoAccountName
        if loggedIn {
            qrImage = nil
            statusText = ""
            return
        }
        refresh()
        let t = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        guard !loading else { return }
        loading = true
        qrImage = nil
        statusText = L.t("正在获取二维码…", "Requesting QR code…")
        Task { @MainActor in
            let qr = await model.guoduoLoginQRStart()
            loading = false
            guard let qr else {
                statusText = L.t("获取二维码失败，请稍后再试", "Could not get a QR code — try again later")
                return
            }
            token = qr.token
            if let img = Self.decodeDataURL(qr.qr) {
                qrImage = img
                statusText = L.t("请用果多「扫一扫」扫描二维码并确认登录",
                                 "Scan with the 果多 app and confirm sign-in")
            } else {
                statusText = L.t("二维码图片无效", "Invalid QR image")
            }
        }
    }

    private func tick() {
        guard window?.isVisible == true, !loggedIn, !token.isEmpty else { return }
        let tk = token
        Task { @MainActor in
            let r = await model.guoduoLoginQRPoll(token: tk)
            guard tk == token else { return }
            switch r.state {
            case "confirmed":
                timer?.invalidate()
                timer = nil
                loggedIn = true
                qrImage = nil
                statusText = L.t("已登录", "Signed in")
                model.refreshGuoduoAccount()
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.0))
                    let name = model.guoduoAccountName
                    if !name.isEmpty { accountName = name }
                    try? await Task.sleep(for: .milliseconds(900))
                    window?.close()
                }
            case "scanned":
                statusText = L.t("已扫码，请在手机上点「确认登录」", "Scanned — confirm on your phone")
            case "expired", "canceled":
                statusText = L.t("二维码已过期，点「换一张」重试", "QR code expired — tap New QR code")
            default:
                break
            }
        }
    }

    func logout() {
        Task { @MainActor in
            await model.guoduoLogout()
            loggedIn = false
            accountName = ""
            start()
        }
    }

    private static func decodeDataURL(_ s: String) -> NSImage? {
        guard let comma = s.firstIndex(of: ",") else { return nil }
        let b64 = String(s[s.index(after: comma)...])
        guard let data = Data(base64Encoded: b64) else { return nil }
        return NSImage(data: data)
    }
}

struct GuoDuoLoginView: View {
    @ObservedObject var controller: GuoDuoLoginController

    var body: some View {
        VStack(spacing: 14) {
            Text(L.t("果多账号", "GuoDuo account")).font(.headline)
            if controller.loggedIn {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 56)).foregroundStyle(.secondary)
                Text(controller.accountName.isEmpty ? L.t("已登录", "Signed in") : controller.accountName)
                    .font(.body.weight(.semibold))
                Button(L.t("退出登录", "Sign out")) { controller.logout() }
            } else {
                Group {
                    if let img = controller.qrImage {
                        Image(nsImage: img).interpolation(.none).resizable()
                            .frame(width: 230, height: 230)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.12))
                                .frame(width: 230, height: 230)
                            if controller.loading { ProgressView() }
                        }
                    }
                }
                Text(controller.statusText).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(height: 40)
                Button(L.t("换一张", "New QR code")) { controller.refresh() }
                    .disabled(controller.loading)
            }
        }
        .padding(24)
        .frame(width: 340, height: 400)
    }
}
