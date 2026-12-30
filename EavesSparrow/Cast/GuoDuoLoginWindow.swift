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
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 460),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        EavesWindowChrome.style(w, title: L.t("果多账号", "GuoDuo account"))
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
        ZStack {
            EavesWindowBackground()
            VStack(spacing: 14) {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(LinearGradient(colors: [Color.accentColor, Color.purple.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: "play.tv.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    }
                    .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("果多账号", "GuoDuo account"))
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(EavesTheme.text)
                        Text(L.t("扫码登录以接收果多 TV 投屏", "Scan to sign in for GuoDuo casting"))
                            .font(.system(size: 11)).foregroundStyle(EavesTheme.subtext)
                    }
                    Spacer()
                }
                .padding(.top, 24)

                if controller.loggedIn {
                    VStack(spacing: 12) {
                        ZStack {
                            Circle().fill(EavesTheme.surfaceStrong).frame(width: 74, height: 74)
                            Image(systemName: "person.crop.circle.fill").font(.system(size: 50)).foregroundStyle(Color.accentColor)
                        }
                        Text(controller.accountName.isEmpty ? L.t("已登录", "Signed in") : controller.accountName)
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(EavesTheme.text)
                        Button(L.t("退出登录", "Sign out")) { controller.logout() }
                            .buttonStyle(EavesSecondaryButtonStyle())
                    }
                    .frame(maxWidth: .infinity).eavesCard(padding: 20)
                    Spacer()
                } else {
                    VStack(spacing: 12) {
                        Group {
                            if let img = controller.qrImage {
                                Image(nsImage: img).interpolation(.none).resizable().scaledToFit()
                                    .frame(width: 214, height: 214)
                                    .padding(8).background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            } else {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08))
                                        .frame(width: 230, height: 230)
                                    if controller.loading { ProgressView().controlSize(.small) }
                                }
                            }
                        }
                        Text(controller.statusText)
                            .font(.system(size: 12)).foregroundStyle(EavesTheme.subtext)
                            .multilineTextAlignment(.center).frame(minHeight: 32)
                            .lineLimit(2)
                        Button(L.t("换一张", "New QR code")) { controller.refresh() }
                            .buttonStyle(EavesPrimaryButtonStyle(compact: true))
                            .disabled(controller.loading)
                    }
                    .frame(maxWidth: .infinity).eavesCard(padding: 18)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .frame(width: 380, height: 460)
        .preferredColorScheme(.dark)
    }
}
