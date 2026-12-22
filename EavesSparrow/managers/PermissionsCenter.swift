//
//  PermissionsCenter.swift
//  eavesparrow
//
//  设置 → 权限：集中展示 7 项系统权限的状态，并提供「一键开启」流程。
//  macOS 不允许 App 自己授权：可弹框的（相机/日历/提醒/通知）主动 request；
//  只能手动开的（辅助功能/本地网络/自动化）深链到系统设置对应面板。
//

import AppKit
import AVFoundation
import Defaults
import EventKit
import SwiftUI
import UserNotifications

/// 语言辅助（跟随系统/应用语言；语言切换后会重启 App）
enum PT {
    static var isZH: Bool { (Locale.preferredLanguages.first ?? "en").hasPrefix("zh") }
    static func t(_ zh: String, _ en: String) -> String { isZH ? zh : en }
}

enum PermKind: String, CaseIterable, Identifiable {
    case camera, calendar, reminders, notifications, localNetwork, automation, accessibility

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .camera: return "web.camera"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        case .notifications: return "bell.badge"
        case .localNetwork: return "network"
        case .automation: return "applescript"
        case .accessibility: return "accessibility"
        }
    }

    var title: String {
        switch self {
        case .camera: return PT.t("相机", "Camera")
        case .calendar: return PT.t("日历", "Calendars")
        case .reminders: return PT.t("提醒事项", "Reminders")
        case .notifications: return PT.t("通知", "Notifications")
        case .localNetwork: return PT.t("本地网络", "Local Network")
        case .automation: return PT.t("自动化（AppleEvents）", "Automation (AppleEvents)")
        case .accessibility: return PT.t("辅助功能", "Accessibility")
        }
    }

    var purpose: String {
        switch self {
        case .camera: return PT.t("刘海摄像头镜像", "Mirror the camera in the notch")
        case .calendar: return PT.t("主页显示日程", "Show calendar events on the home tab")
        case .reminders: return PT.t("待办 tab 与主页待办", "To-do tab and home agenda")
        case .notifications: return PT.t("投屏 / 互传 / 服务状态通知", "Cast / transfer / service notifications")
        case .localNetwork: return PT.t("DLNA、Google Cast、LocalSend、网页上传", "DLNA, Google Cast, LocalSend, web upload")
        case .automation: return PT.t("控制音乐 App、写入系统备忘录", "Control Music and write notes into Notes")
        case .accessibility: return PT.t("替换系统音量/亮度 HUD（媒体键拦截）", "Replace system volume / brightness HUD")
        }
    }

    /// 可由 App 主动弹出系统授权框的
    var canPrompt: Bool {
        switch self {
        case .camera, .calendar, .reminders, .notifications, .automation: return true
        default: return false
        }
    }

    /// 系统设置里对应的隐私面板
    var settingsURL: String {
        switch self {
        case .camera: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        case .calendar: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        case .reminders: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders"
        case .accessibility: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .localNetwork: return "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork"
        case .automation: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        case .notifications: return "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        }
    }
}

enum PermState {
    case authorized, denied, notDetermined, unknown
}

@MainActor
final class PermissionsCenterModel: ObservableObject {
    static let shared = PermissionsCenterModel()

    @Published var states: [PermKind: PermState] = [:]

    private let eventStore = EKEventStore()

    private static func mapAV(_ s: AVAuthorizationStatus) -> PermState {
        switch s {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        case .denied, .restricted: return .denied
        @unknown default: return .unknown
        }
    }

    private static func mapEK(_ s: EKAuthorizationStatus) -> PermState {
        switch s {
        case .fullAccess: return .authorized
        case .notDetermined: return .notDetermined
        case .denied, .restricted, .writeOnly: return .denied
        @unknown default: return .unknown
        }
    }

    func refresh() async {
        var s: [PermKind: PermState] = [:]
        s[.camera] = Self.mapAV(AVCaptureDevice.authorizationStatus(for: .video))
        s[.calendar] = Self.mapEK(EKEventStore.authorizationStatus(for: .event))
        s[.reminders] = Self.mapEK(EKEventStore.authorizationStatus(for: .reminder))

        let ns = await UNUserNotificationCenter.current().notificationSettings()
        switch ns.authorizationStatus {
        case .authorized, .provisional, .ephemeral: s[.notifications] = .authorized
        case .denied: s[.notifications] = .denied
        case .notDetermined: s[.notifications] = .notDetermined
        @unknown default: s[.notifications] = .unknown
        }

        let ax = await XPCHelperClient.shared.isAccessibilityAuthorized()
        s[.accessibility] = ax ? .authorized : .unknown

        // 自动化：用 AEDeterminePermissionToAutomateTarget 查 Notes / Music 的真实状态
        switch await AutomationPermission.combinedAsync() {
        case .authorized: s[.automation] = .authorized
        case .denied: s[.automation] = .denied
        case .notDetermined: s[.automation] = .notDetermined
        case .unknown: s[.automation] = .unknown
        }

        // 本地网络：系统没有查询 API（只能靠首次访问局域网时按需弹框）
        s[.localNetwork] = .unknown

        states = s
    }

    /// 触发某一项的授权：可弹框的弹框；辅助功能 → 系统引导；其余 → 打开系统设置面板
    func request(_ kind: PermKind) async {
        switch kind {
        case .camera:
            _ = await AVCaptureDevice.requestAccess(for: .video)
        case .calendar:
            _ = try? await eventStore.requestFullAccessToEvents()
        case .reminders:
            _ = try? await eventStore.requestFullAccessToReminders()
        case .notifications:
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        case .automation:
            _ = await AutomationPermission.requestAllAsync()
        case .localNetwork:
            LocalNetworkProbe.trigger()
        case .accessibility:
            XPCHelperClient.shared.requestAccessibilityAuthorization()
        }
        await refresh()
    }

    func openSettings(_ kind: PermKind) {
        if let url = URL(string: kind.settingsURL) {
            NSWorkspace.shared.open(url)
        }
    }

    /// 一键开启：依次触发可弹框的请求；剩下只能手动开的 → 打开第一个的设置面板
    func enableAll() async {
        await refresh()
        for kind in PermKind.allCases where kind.canPrompt {
            // automation 在目标 App 未运行时查到的状态是 unknown，也一并尝试
            if states[kind] == .notDetermined || (kind == .automation && states[kind] == .unknown) {
                await request(kind)
            }
        }
        await refresh()
        // 只在确实有「能处理的未授权项」时才跳系统设置：
        // 被拒绝的可弹框项 → 对应隐私面板；辅助功能未授权 → 引导 + 设置面板。
        // localNetwork / automation 属于「系统按需询问」，不再主动弹设置页。
        if let denied = PermKind.allCases.first(where: { $0.canPrompt && states[$0] == .denied }) {
            openSettings(denied)
        } else if states[.accessibility] != .authorized {
            await request(.accessibility)
            openSettings(.accessibility)
        }
    }
}

// MARK: - SwiftUI

struct PermissionsSettings: View {
    @ObservedObject private var model = PermissionsCenterModel.shared
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PT.t("一键开启全部权限", "Enable all permissions"))
                            .font(.headline)
                        Text(PT.t("系统会依次弹出可申请项目的授权框；其余项目会打开对应的系统设置面板（macOS 不允许 App 自己授权）。",
                                  "Promptable items ask for permission in turn; the rest open the matching System Settings pane (macOS never lets an app grant itself access)."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button {
                        Task {
                            busy = true
                            await model.enableAll()
                            busy = false
                        }
                    } label: {
                        Label(PT.t("一键开启", "Enable All"), systemImage: "lock.open")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                }
            } header: {
                Text(PT.t("权限中心", "Permissions center"))
            }

            Section {
                ForEach(PermKind.allCases) { kind in
                    PermissionRow(
                        kind: kind,
                        state: model.states[kind] ?? .unknown,
                        onRequest: { Task { await model.request(kind) } },
                        onOpen: { model.openSettings(kind) }
                    )
                }
            } header: {
                Text(PT.t("系统权限", "System permissions"))
            } footer: {
                Text(PT.t("「自动化」可点开启直接弹系统授权框（控制备忘录 / 音乐）。「本地网络」系统没有查询接口，由系统在首次访问局域网时询问；点「触发授权」可主动触发弹框。",
                          "Automation can be requested directly (Notes / Music). Local Network has no status API — macOS asks on first LAN access; press Trigger to prompt it."))
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(PT.t("权限", "Permissions"))
        .task { await model.refresh() }
    }
}

private struct PermissionRow: View {
    let kind: PermKind
    let state: PermState
    let onRequest: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: kind.icon)
                .font(.system(size: 14))
                .frame(width: 22)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.title)
                Text(kind.purpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            badge
            if state != .authorized {
                if kind.canPrompt && (state == .notDetermined || (kind == .automation && state == .unknown)) {
                    Button(PT.t("开启", "Allow")) { onRequest() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                } else if kind == .accessibility {
                    Button(PT.t("开启", "Allow")) { onRequest() }
                        .controlSize(.small)
                    Button(PT.t("设置", "Settings")) { onOpen() }
                        .controlSize(.small)
                } else if kind == .localNetwork {
                    Button(PT.t("触发授权", "Trigger")) { onRequest() }
                        .controlSize(.small)
                    Button(PT.t("设置", "Settings")) { onOpen() }
                        .controlSize(.small)
                } else {
                    Button(PT.t("去设置", "Open Settings")) { onOpen() }
                        .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder private var badge: some View {
        switch state {
        case .authorized:
            pill(PT.t("已授权", "Allowed"), .green)
        case .denied:
            pill(PT.t("已拒绝", "Denied"), .red)
        case .notDetermined:
            pill(PT.t("未授权", "Not allowed"), .orange)
        case .unknown:
            if kind == .accessibility {
                pill(PT.t("未授权", "Not allowed"), .orange)
            } else {
                pill(PT.t("系统按需询问", "Asked on demand"), .secondary)
            }
        }
    }

    private func pill(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundStyle(color)
    }
}
