//
//  SettingsView.swift
//  eavesparrow
//
//  Created by Richard Kunkli on 07/08/2024.
//

import Defaults
import EventKit
import Foundation
import KeyboardShortcuts
import LyricsCore
import Sparkle
import SwiftUI
import SwiftUIIntrospect

struct SettingsView: View {
    static let switchTabNotification = Notification.Name("EavesSparrow.settings.switchTab")
    /// 窗口还没建好时收到切页请求（如菜单栏「搜索歌词…」）→ onAppear 时消费
    static var pendingTab: String?
    @State private var selectedTab = "General"
    @State private var accentColorUpdateTrigger = UUID()
    @ObservedObject private var installer = PluginInstaller.shared

    let updaterController: SPUStandardUpdaterController?

    /// F-05 侧栏「插件」徽标：有可装 →「N 个可装」；否则有更新 →「有更新」
    private var pluginsBadge: String? {
        let declined = Set(Defaults[.featurePluginsDeclined])
        let missing = PluginKind.featureKinds.filter { installer.installed[$0] == nil && !declined.contains($0.rawValue) }.count
        if missing > 0 {
            return L.t("\(missing) 个可装", "\(missing) available")
        }
        if PluginKind.featureKinds.contains(where: { installer.outdated[$0] != nil }) {
            return L.t("有更新", "Updates")
        }
        return nil
    }

    init(updaterController: SPUStandardUpdaterController? = nil) {
        self.updaterController = updaterController
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedTab) {
                Section {
                    NavigationLink(value: "General") {
                        Label("General", systemImage: "gear")
                    }
                    NavigationLink(value: "Appearance") {
                        Label("Appearance", systemImage: "eye")
                    }
                    NavigationLink(value: "Advanced") {
                        Label("Advanced", systemImage: "gearshape.2")
                    }
                }
                Section("Notch") {
                    NavigationLink(value: "HUD") {
                        Label("HUDs", systemImage: "dial.medium.fill")
                    }
                    NavigationLink(value: "Battery") {
                        Label("Battery", systemImage: "battery.100.bolt")
                    }
                }
                Section("Content") {
                    NavigationLink(value: "Media") {
                        Label("Media", systemImage: "play.laptopcomputer")
                    }
                    NavigationLink(value: "Lyrics") {
                        Label("Lyrics", systemImage: "quote.bubble")
                    }
                    NavigationLink(value: "Calendar") {
                        Label("Calendar", systemImage: "calendar")
                    }
                }
                Section("Tools") {
                    NavigationLink(value: "Plugins") {
                        HStack(spacing: 5) {
                            Label(L.t("插件", "Plugins"), systemImage: "puzzlepiece.extension")
                            Spacer(minLength: 0)
                            if let badge = pluginsBadge {
                                Text(badge)
                                    .font(.system(size: 9, weight: .semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    NavigationLink(value: "Shelf") {
                        Label("Shelf", systemImage: "books.vertical")
                    }
                    if installer.installed[.featureClipboard] != nil {
                        NavigationLink(value: "Clipboard") {
                            Label("Clipboard", systemImage: "doc.on.clipboard")
                        }
                    }
                    if installer.installed[.featureTodo] != nil {
                        NavigationLink(value: "Todo") {
                            Label("Todo", systemImage: "checklist")
                        }
                    }
                    if installer.installed[.featureNotes] != nil {
                        NavigationLink(value: "Notes") {
                            Label("Notes", systemImage: "pencil.line")
                        }
                    }
                    if installer.installed[.featureMessauto] != nil {
                        NavigationLink(value: "VerificationCodes") {
                            Label {
                                HStack(spacing: 5) {
                                    Text("Verification Codes")
                                    Text("New")
                                        .font(.system(size: 9, weight: .semibold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                                        .foregroundStyle(Color.accentColor)
                                }
                            } icon: {
                                Image(systemName: "number.square")
                            }
                        }
                    }
                }
                Section("Connect") {
                    NavigationLink(value: "Transfer") {
                        Label("Transfer", systemImage: "square.and.arrow.up.on.square")
                    }
                    NavigationLink(value: "Cast") {
                        Label("Cast", systemImage: "tv")
                    }
                }
                Section("System") {
                    NavigationLink(value: "Shortcuts") {
                        Label("Shortcuts", systemImage: "keyboard")
                    }
                    NavigationLink(value: "Permissions") {
                        Label("Permissions", systemImage: "lock.shield")
                    }
                }
                Section {
                    NavigationLink(value: "About") {
                        Label("About", systemImage: "info.circle")
                    }
                }
            }
            .listStyle(SidebarListStyle())
            .tint(.effectiveAccent)
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(200)
        } detail: {
            VStack(spacing: 0) {
                if FeatureOnboarding.bannerVisible {
                    FeatureMigrationBanner()
                }
                Group {
                    switch selectedTab {
                case "General":
                    GeneralSettings()
                case "Appearance":
                    Appearance()
                case "Media":
                    Media()
                case "Lyrics":
                    LyricsSettings()
                case "Calendar":
                    CalendarSettings()
                case "HUD":
                    HUD()
                case "Battery":
                    Charge()
                case "Shelf":
                    Shelf()
                case "Plugins":
                    FeaturePluginsSettings()
                case "Clipboard":
                    ClipboardSettings()
                case "Todo":
                    TodoSettings()
                case "Notes":
                    NotesSettings()
                case "VerificationCodes":
                    MessAutoSettingsView(openPermissions: { selectedTab = "Permissions" })
                case "Transfer":
                    TransferSettings()
                case "Cast":
                    CastSettings()
                case "Shortcuts":
                    Shortcuts()
                case "Permissions":
                    PermissionsSettings()
                case "Extensions":
                    GeneralSettings()
                case "Advanced":
                    Advanced()
                case "About":
                    if let controller = updaterController {
                        About(updaterController: controller)
                    } else {
                        // Fallback with a default controller
                        About(
                            updaterController: SPUStandardUpdaterController(
                                startingUpdater: false, updaterDelegate: nil,
                                userDriverDelegate: nil))
                    }
                default:
                    GeneralSettings()
                }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .sidebarToggle)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("")
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 700)
        .background(Color(NSColor.windowBackgroundColor))
        .tint(.effectiveAccent)
        .id(accentColorUpdateTrigger)
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("AccentColorChanged"))) { _ in
            accentColorUpdateTrigger = UUID()
        }
        .onReceive(NotificationCenter.default.publisher(for: SettingsView.switchTabNotification)) { note in
            if let tab = note.object as? String {
                selectedTab = tab
                SettingsView.pendingTab = nil
            }
        }
        .onAppear {
            if let tab = SettingsView.pendingTab {
                selectedTab = tab
                SettingsView.pendingTab = nil
            }
        }
    }
}

struct GeneralSettings: View {
    @State private var screens: [(uuid: String, name: String)] = NSScreen.screens.compactMap { screen in
        guard let uuid = screen.displayUUID else { return nil }
        return (uuid, screen.localizedName)
    }
    @EnvironmentObject var vm: EavesSparrowViewModel
    @ObservedObject var coordinator = EavesSparrowViewCoordinator.shared

    @Default(.showEmojis) var showEmojis
    @Default(.gestureSensitivity) var gestureSensitivity
    @Default(.minimumHoverDuration) var minimumHoverDuration
    @Default(.nonNotchHeight) var nonNotchHeight
    @Default(.nonNotchHeightMode) var nonNotchHeightMode
    @Default(.notchHeight) var notchHeight
    @Default(.notchHeightMode) var notchHeightMode
    @Default(.showOnAllDisplays) var showOnAllDisplays
    @Default(.automaticallySwitchDisplay) var automaticallySwitchDisplay
    @Default(.enableGestures) var enableGestures
    @Default(.openNotchOnHover) var openNotchOnHover
    @Default(.appLanguage) var appLanguage
    @State private var showLanguageRestartAlert = false
    @State private var launchAtLoginOn: Bool = LaunchAtLoginManager.isEnabled
    @State private var launchAtLoginError: String?

    var body: some View {
        Form {
            Section {
                Picker("Language", selection: $appLanguage) {
                    Text("Follow System").tag(LanguageManager.systemValue)
                    Divider()
                    ForEach(LanguageManager.available) { lang in
                        Text(lang.name).tag(lang.code)
                    }
                }
                .onChange(of: appLanguage) {
                    LanguageManager.applyStoredLanguage()
                    showLanguageRestartAlert = true
                }
            } header: {
                Text("Language")
            } footer: {
                Text("Follow System uses the macOS language. Choosing a language restarts the app to apply it.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: Binding(
                    get: { Defaults[.menubarIcon] },
                    set: { Defaults[.menubarIcon] = $0 }
                )) {
                    Text("Show menu bar icon")
                }
                .tint(.effectiveAccent)
                Toggle(isOn: Binding(
                    get: { launchAtLoginOn },
                    set: { newValue in
                        launchAtLoginOn = newValue
                        if !LaunchAtLoginManager.setEnabled(newValue) {
                            launchAtLoginOn = LaunchAtLoginManager.isEnabled
                            launchAtLoginError = L.t("设置登录项失败，详情见日志。", "Failed to update the login item — see logs.")
                        }
                    }
                )) {
                    Text("Launch at login")
                }
                .onAppear { launchAtLoginOn = LaunchAtLoginManager.isEnabled }
                .alert(L.t("登录时启动", "Launch at login"), isPresented: Binding(
                    get: { launchAtLoginError != nil },
                    set: { if !$0 { launchAtLoginError = nil } }
                )) {
                    Button("OK") { launchAtLoginError = nil }
                } message: {
                    Text(launchAtLoginError ?? "")
                }
                Defaults.Toggle(key: .showOnAllDisplays) {
                    Text("Show on all displays")
                }
                .onChange(of: showOnAllDisplays) {
                    NotificationCenter.default.post(
                        name: Notification.Name.showOnAllDisplaysChanged, object: nil)
                }
                Picker("Preferred display", selection: $coordinator.preferredScreenUUID) {
                    ForEach(screens, id: \.uuid) { screen in
                        Text(screen.name).tag(screen.uuid as String?)
                    }
                }
                .onChange(of: NSScreen.screens) {
                    screens = NSScreen.screens.compactMap { screen in
                        guard let uuid = screen.displayUUID else { return nil }
                        return (uuid, screen.localizedName)
                    }
                }
                .disabled(showOnAllDisplays)
                
                Defaults.Toggle(key: .automaticallySwitchDisplay) {
                    Text("Automatically switch displays")
                }
                    .onChange(of: automaticallySwitchDisplay) {
                        NotificationCenter.default.post(
                            name: Notification.Name.automaticallySwitchDisplayChanged, object: nil)
                    }
                    .disabled(showOnAllDisplays)
            } header: {
                Text("System features")
            }

            Section {
                Picker(
                    selection: $notchHeightMode,
                    label:
                        Text("Notch height on notch displays")
                ) {
                    Text("Match real notch height")
                        .tag(WindowHeightMode.matchRealNotchSize)
                    Text("Match menu bar height")
                        .tag(WindowHeightMode.matchMenuBar)
                    Text("Custom height")
                        .tag(WindowHeightMode.custom)
                }
                .onChange(of: notchHeightMode) {
                    switch notchHeightMode {
                    case .matchRealNotchSize:
                        notchHeight = 38
                    case .matchMenuBar:
                        notchHeight = 44
                    case .custom:
                        notchHeight = 38
                    }
                    NotificationCenter.default.post(
                        name: Notification.Name.notchHeightChanged, object: nil)
                }
                if notchHeightMode == .custom {
                    Slider(value: $notchHeight, in: 15...45, step: 1) {
                        Text("Custom notch size - \(notchHeight, specifier: "%.0f")")
                    }
                    .onChange(of: notchHeight) {
                        NotificationCenter.default.post(
                            name: Notification.Name.notchHeightChanged, object: nil)
                    }
                }
                Picker("Notch height on non-notch displays", selection: $nonNotchHeightMode) {
                    Text("Match menubar height")
                        .tag(WindowHeightMode.matchMenuBar)
                    Text("Match real notch height")
                        .tag(WindowHeightMode.matchRealNotchSize)
                    Text("Custom height")
                        .tag(WindowHeightMode.custom)
                }
                .onChange(of: nonNotchHeightMode) {
                    switch nonNotchHeightMode {
                    case .matchMenuBar:
                        nonNotchHeight = 24
                    case .matchRealNotchSize:
                        nonNotchHeight = 32
                    case .custom:
                        nonNotchHeight = 32
                    }
                    NotificationCenter.default.post(
                        name: Notification.Name.notchHeightChanged, object: nil)
                }
                if nonNotchHeightMode == .custom {
                    Slider(value: $nonNotchHeight, in: 0...40, step: 1) {
                        Text("Custom notch size - \(nonNotchHeight, specifier: "%.0f")")
                    }
                    .onChange(of: nonNotchHeight) {
                        NotificationCenter.default.post(
                            name: Notification.Name.notchHeightChanged, object: nil)
                    }
                }
            } header: {
                Text("Notch sizing")
            }

            NotchBehaviour()

            gestureControls()
        }
        .toolbar {
            Button("Quit app") {
                NSApp.terminate(self)
            }
            .controlSize(.extraLarge)
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("General")
        .onChange(of: openNotchOnHover) {
            if !openNotchOnHover {
                enableGestures = true
            }
        }
        .alert("Restart Required", isPresented: $showLanguageRestartAlert) {
            Button("Restart Now") {
                ApplicationRelauncher.restart()
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text("The app needs to restart to apply the new language.")
        }
    }

    @ViewBuilder
    func gestureControls() -> some View {
        Section {
            Defaults.Toggle(key: .enableGestures) {
                Text("Enable gestures")
            }
                .disabled(!openNotchOnHover)
            if enableGestures {
                Defaults.Toggle(key: .gestureTabSwitchEnabled) {
                    Text("Switch tabs with horizontal gestures")
                }
                Defaults.Toggle(key: .gestureMediaSwipeEnabled) {
                    Text("Change media with horizontal gestures")
                }
                Defaults.Toggle(key: .hoverSwitchTabs) {
                    Text("Switch tabs on hover")
                }
                Slider(value: $gestureSensitivity, in: 100...300, step: 100) {
                    HStack {
                        Text("Gesture sensitivity")
                        Spacer()
                        Text(
                            Defaults[.gestureSensitivity] == 100
                                ? "High" : Defaults[.gestureSensitivity] == 200 ? "Medium" : "Low"
                        )
                        .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            HStack {
                Text("Gesture control")
                customBadge(text: "Beta")
            }
        } footer: {
            Text(
                "Two-finger swipe: left/right on the open notch switches tabs; left/right on the closed notch changes track. Vertical scrolling always stays with the content (notes, todo, shelves)."
            )
            .multilineTextAlignment(.trailing)
            .foregroundStyle(.secondary)
            .font(.caption)
        }
    }

    @ViewBuilder
    func NotchBehaviour() -> some View {
        Section {
            Defaults.Toggle(key: .openNotchOnHover) {
                Text("Open notch on hover")
            }
            Defaults.Toggle(key: .enableHaptics) {
                    Text("Enable haptic feedback")
            }
            Toggle("Remember last tab", isOn: $coordinator.openLastTabByDefault)
            if openNotchOnHover {
                Slider(value: $minimumHoverDuration, in: 0...1, step: 0.1) {
                    HStack {
                        Text("Hover delay")
                        Spacer()
                        Text("\(minimumHoverDuration, specifier: "%.1f")s")
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: minimumHoverDuration) {
                    NotificationCenter.default.post(
                        name: Notification.Name.notchHeightChanged, object: nil)
                }
            }
        } header: {
            Text("Notch behavior")
        }
    }
}

struct Charge: View {
    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showBatteryIndicator) {
                    Text("Show battery indicator")
                }
                Defaults.Toggle(key: .showPowerStatusNotifications) {
                    Text("Show power status notifications")
                }
            } header: {
                Text("General")
            }
            Section {
                Defaults.Toggle(key: .showBatteryPercentage) {
                    Text("Show battery percentage")
                }
                Defaults.Toggle(key: .showPowerStatusIcons) {
                    Text("Show power status icons")
                }
            } header: {
                Text("Battery Information")
            }
        }
        .onAppear {
            Task { @MainActor in
                await XPCHelperClient.shared.isAccessibilityAuthorized()
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Battery")
    }
}

//struct Downloads: View {
//    @Default(.selectedDownloadIndicatorStyle) var selectedDownloadIndicatorStyle
//    @Default(.selectedDownloadIconStyle) var selectedDownloadIconStyle
//    var body: some View {
//        Form {
//            warningBadge("We don't support downloads yet", "It will be supported later on.")
//            Section {
//                Defaults.Toggle(key: .enableDownloadListener) {
//                    Text("Show download progress")
//                }
//                    .disabled(true)
//                Defaults.Toggle(key: .enableSafariDownloads) {
//                    Text("Enable Safari Downloads")
//                }
//                    .disabled(!Defaults[.enableDownloadListener])
//                Picker("Download indicator style", selection: $selectedDownloadIndicatorStyle) {
//                    Text("Progress bar")
//                        .tag(DownloadIndicatorStyle.progress)
//                    Text("Percentage")
//                        .tag(DownloadIndicatorStyle.percentage)
//                }
//                Picker("Download icon style", selection: $selectedDownloadIconStyle) {
//                    Text("Only app icon")
//                        .tag(DownloadIconStyle.onlyAppIcon)
//                    Text("Only download icon")
//                        .tag(DownloadIconStyle.onlyIcon)
//                    Text("Both")
//                        .tag(DownloadIconStyle.iconAndAppIcon)
//                }
//
//            } header: {
//                HStack {
//                    Text("Download indicators")
//                    comingSoonTag()
//                }
//            }
//            Section {
//                List {
//                    ForEach([].indices, id: \.self) { index in
//                        Text("\(index)")
//                    }
//                }
//                .frame(minHeight: 96)
//                .overlay {
//                    if true {
//                        Text("No excluded apps")
//                            .foregroundStyle(Color(.secondaryLabelColor))
//                    }
//                }
//                .actionBar(padding: 0) {
//                    Group {
//                        Button {
//                        } label: {
//                            Image(systemName: "plus")
//                                .frame(width: 25, height: 16, alignment: .center)
//                                .contentShape(Rectangle())
//                                .foregroundStyle(.secondary)
//                        }
//
//                        Divider()
//                        Button {
//                        } label: {
//                            Image(systemName: "minus")
//                                .frame(width: 20, height: 16, alignment: .center)
//                                .contentShape(Rectangle())
//                                .foregroundStyle(.secondary)
//                        }
//                    }
//                }
//            } header: {
//                HStack(spacing: 4) {
//                    Text("Exclude apps")
//                    comingSoonTag()
//                }
//            }
//        }
//        .navigationTitle("Downloads")
//    }
//}

struct HUD: View {
    @EnvironmentObject var vm: EavesSparrowViewModel
    @Default(.inlineHUD) var inlineHUD
    @Default(.enableGradient) var enableGradient
    @Default(.optionKeyAction) var optionKeyAction
    @Default(.hudReplacement) var hudReplacement
    @ObservedObject var coordinator = EavesSparrowViewCoordinator.shared
    @State private var accessibilityAuthorized = false
    
    var body: some View {
        Form {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replace system HUD")
                            .font(.headline)
                        Text("Replaces the standard macOS volume, display brightness, and keyboard brightness HUDs with a custom design.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 40)
                    Defaults.Toggle("", key: .hudReplacement)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.large)
                    .disabled(!accessibilityAuthorized)
                }
                
                if !accessibilityAuthorized {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Accessibility access is required to replace the system HUD.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 12) {
                            Button("Request Accessibility") {
                                XPCHelperClient.shared.requestAccessibilityAuthorization()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(.top, 6)
                }
            }
            
            Section {
                Picker("Option key behaviour", selection: $optionKeyAction) {
                    ForEach(OptionKeyAction.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                
                Picker("Progress bar style", selection: $enableGradient) {
                    Text("Hierarchical")
                        .tag(false)
                    Text("Gradient")
                        .tag(true)
                }
                Defaults.Toggle(key: .systemEventIndicatorShadow) {
                    Text("Enable glowing effect")
                }
                Defaults.Toggle(key: .systemEventIndicatorUseAccent) {
                    Text("Tint progress bar with accent color")
                }
            } header: {
                Text("General")
            }
            .disabled(!hudReplacement)
            
            Section {
                Defaults.Toggle(key: .showOpenNotchHUD) {
                    Text("Show HUD in open notch")
                }
                Defaults.Toggle(key: .showOpenNotchHUDPercentage) {
                    Text("Show percentage")
                }
                .disabled(!Defaults[.showOpenNotchHUD])
            } header: {
                HStack {
                    Text("Open Notch")
                    customBadge(text: "Beta")
                }
            }
            .disabled(!hudReplacement)
            
            Section {
                Picker("HUD style", selection: $inlineHUD) {
                    Text("Default")
                        .tag(false)
                    Text("Inline")
                        .tag(true)
                }
                .onChange(of: Defaults[.inlineHUD]) {
                    if Defaults[.inlineHUD] {
                        withAnimation {
                            Defaults[.systemEventIndicatorShadow] = false
                            Defaults[.enableGradient] = false
                        }
                    }
                }
                
                Defaults.Toggle(key: .showClosedNotchHUDPercentage) {
                    Text("Show percentage")
                }
            } header: {
                Text("Closed Notch")
            }
            .disabled(!Defaults[.hudReplacement])
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("HUDs")
        .task {
            accessibilityAuthorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
        }
        .onAppear {
            XPCHelperClient.shared.startMonitoringAccessibilityAuthorization()
        }
        .onDisappear {
            XPCHelperClient.shared.stopMonitoringAccessibilityAuthorization()
        }
        .onReceive(NotificationCenter.default.publisher(for: .accessibilityAuthorizationChanged)) { notification in
            if let granted = notification.userInfo?["granted"] as? Bool {
                accessibilityAuthorized = granted
            }
        }
    }
}

struct Media: View {
    @Default(.waitInterval) var waitInterval
    @Default(.mediaController) var mediaController
    @ObservedObject var coordinator = EavesSparrowViewCoordinator.shared
    @Default(.hideNotchOption) var hideNotchOption
    @Default(.enableSneakPeek) private var enableSneakPeek
    @Default(.sneakPeekStyles) var sneakPeekStyles

    @Default(.enableLyrics) var enableLyrics

    var body: some View {
        Form {
            Section {
                Picker("Music Source", selection: $mediaController) {
                    ForEach(availableMediaControllers) { controller in
                        Text(controller.rawValue).tag(controller)
                    }
                }
                .onChange(of: mediaController) { _, _ in
                    NotificationCenter.default.post(
                        name: Notification.Name.mediaControllerChanged,
                        object: nil
                    )
                }
            } header: {
                Text("Media Source")
            } footer: {
                if MusicManager.shared.isNowPlayingDeprecated {
                    HStack {
                        Text("YouTube Music requires this third-party app to be installed: ")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                        Link(
                            "https://github.com/pear-devs/pear-desktop",
                            destination: URL(string: "https://github.com/pear-devs/pear-desktop")!
                        )
                        .font(.caption)
                        .foregroundColor(.blue)  // Ensures it's visibly a link
                    }
                } else {
                    Text(
                        "'Now Playing' was the only option on previous versions and works with all media apps."
                    )
                    .foregroundStyle(.secondary)
                    .font(.caption)
                }
            }
            
            Section {
                Toggle(
                    "Show music live activity",
                    isOn: $coordinator.musicLiveActivityEnabled.animation()
                )
                Toggle("Show sneak peek on playback changes", isOn: $enableSneakPeek)
                Picker("Sneak Peek Style", selection: $sneakPeekStyles) {
                    ForEach(SneakPeekStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                HStack {
                    Stepper(value: $waitInterval, in: 0...10, step: 1) {
                        HStack {
                            Text("Media inactivity timeout")
                            Spacer()
                            Text("\(Defaults[.waitInterval], specifier: "%.0f") seconds")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Picker(
                    selection: $hideNotchOption,
                    label:
                        HStack {
                            Text("Full screen behavior")
                            customBadge(text: "Beta")
                        }
                ) {
                    Text("Hide for all apps").tag(HideNotchOption.always)
                    Text("Hide for media app only").tag(
                        HideNotchOption.nowPlayingOnly)
                    Text("Never hide").tag(HideNotchOption.never)
                }
            } header: {
                Text("Media playback live activity")
            }
            
            Section {
                MusicSlotConfigurationView()
            } header: {
                Text("Media controls")
            }  footer: {
                Text("Customize which controls appear in the music player. Volume expands when active.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Media")
    }

    // Only show controller options that are available on this macOS version
    private var availableMediaControllers: [MediaControllerType] {
        if MusicManager.shared.isNowPlayingDeprecated {
            return MediaControllerType.allCases.filter { $0 != .nowPlaying }
        } else {
            return MediaControllerType.allCases
        }
    }
}

struct LyricsSettings: View {
    @Default(.enableLyrics) var enableLyrics
    @Default(.lyricsPreferredProvider) var lyricsPreferredProvider
    @Default(.lyricsUseNetease) var useNetease
    @Default(.lyricsUseQQ) var useQQ
    @Default(.lyricsUseKugou) var useKugou
    @Default(.lyricsUseLRCLIB) var useLRCLIB
    @Default(.lyricsLocalFolderName) var localFolderName
    @Default(.lyricsDesktopFontSize) var desktopFontSize
    // [eavesparrow] 歌词三项
    @Default(.lyricsOffsetMs) var lyricsOffsetMs
    @Default(.lyricsDesktopShowTranslation) var showTranslation
    @Default(.lyricsDesktopFontDesign) var fontDesign
    @Default(.lyricsDesktopColorHex) var colorHex
    @Default(.lyricsDesktopOutline) var outline
    @Default(.lyricsDesktopOpacity) var opacity
    @Default(.lyricsDesktopBackground) var showBackground
    @Default(.lyricsDesktopGlow) var glow
    @Default(.lyricsDesktopShowNext) var showNext
    @Default(.lyricsDesktopMouseHide) var mouseHide
    @Default(.lyricsDesktopHideOnPause) var hideOnPause
    @Default(.lyricsDesktopClickThrough) var clickThrough
    @Default(.lyricsMenuBarEnabled) var menuBarLyrics
    @Default(.lyricsMenuBarMergeWithIcon) var menuBarMerge
    @Default(.lyricsChineseConvert) var chineseConvert
    @Default(.lyricsFilterEnabled) var filterEnabled
    @Default(.lyricsFilterRules) var filterRules
    @Default(.lyricsUseGecimi) var useGecimi
    @Default(.lyricsUseSyair) var useSyair
    @Default(.lyricsUseKuwo) var useKuwo
    @Default(.lyricsStrictSearch) var strictSearch
    @Default(.lyricsPreferBilingual) var preferBilingual
    @Default(.lyricsDesktopSingleLine) var singleLine
    @Default(.lyricsDesktopVertical) var vertical
    @Default(.lyricsDesktopFurigana) var furigana
    @Default(.lyricsDesktopProgressColorHex) var progressColorHex
    @Default(.lyricsDesktopShadowColorHex) var shadowColorHex
    @Default(.lyricsFollowPlayer) var followPlayer
    @Default(.lyricsTouchBarEnabled) var touchBarEnabled
    @State private var cacheCount = LyricsManager.diskCacheCount()
    @State private var manualTitle = ""
    @State private var manualArtist = ""
    @State private var manualHint: String?
    @ObservedObject private var lyricsManager = LyricsManager.shared

    /// 用当前播放的歌曲填充手动搜索输入框
    private func prefillManualFromCurrent(force: Bool) {
        let mm = MusicManager.shared
        let title = mm.songTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = mm.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeholders: Set<String> = ["", "I'm Handsome", "Not Playing", "Song"]
        guard !placeholders.contains(title) else { return }
        if force || manualTitle.trimmingCharacters(in: .whitespaces).isEmpty { manualTitle = title }
        if force || manualArtist.trimmingCharacters(in: .whitespaces).isEmpty { manualArtist = artist }
    }

    private func runManualSearch() {
        var title = manualTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        var artist = manualArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty {
            prefillManualFromCurrent(force: true)
            title = manualTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            artist = manualArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !title.isEmpty else {
            manualHint = L.t("先填歌曲名（留空会自动用当前播放的歌曲）",
                             "Enter a song title (empty = use the current playing song)")
            return
        }
        manualHint = nil
        let dur = MusicManager.shared.songDuration
        lyricsManager.searchCandidates(title: title, artist: artist, duration: dur > 0 ? dur : 180)
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .enableLyrics) {
                    Text("Fetch lyrics automatically")
                }
            } header: {
                Text("Lyrics")
            } footer: {
                Text("Lyrics are fetched for the current song and shown in the desktop lyrics window below.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Defaults.Toggle(key: .lyricsUseNetease) {
                    Text("NetEase Cloud Music")
                }
                Defaults.Toggle(key: .lyricsUseQQ) {
                    Text("QQ Music")
                }
                Defaults.Toggle(key: .lyricsUseKugou) {
                    Text("Kugou Music")
                }
                Defaults.Toggle(key: .lyricsUseLRCLIB) {
                    Text("lrclib.net (fallback)")
                }
                Defaults.Toggle(key: .lyricsUseGecimi) {
                    Text("Gecimi")
                }
                Defaults.Toggle(key: .lyricsUseSyair) {
                    Text("Syair")
                }
                Defaults.Toggle(key: .lyricsUseKuwo) {
                    Text("Kuwo Music")
                }
                Picker("Preferred source", selection: $lyricsPreferredProvider) {
                    Text("Auto").tag("auto")
                    Text("NetEase Cloud Music").tag("netease")
                    Text("QQ Music").tag("qq")
                    Text("Kugou Music").tag("kugou")
                    Text("Kuwo Music").tag("kuwo")
                }
                Defaults.Toggle(key: .lyricsStrictSearch) {
                    Text(L.t("精确搜索（只接受歌名+歌手匹配）", "Strict search (title+artist must match)"))
                }
                Defaults.Toggle(key: .lyricsPreferBilingual) {
                    Text(L.t("优先双语歌词", "Prefer bilingual lyrics"))
                }
            } header: {
                Text("Lyrics sources")
            }

            Section {
                HStack {
                    if localFolderName.isEmpty {
                        Text("No folder selected").foregroundStyle(.secondary)
                    } else {
                        Text(localFolderName).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    if !localFolderName.isEmpty {
                        Button("Clear") { clearLocalFolder() }
                    }
                    Button("Choose…") { chooseLocalFolder() }
                }
            } header: {
                Text("Local LRC folder")
            } footer: {
                Text("LRC / LRCX files matching the song title in this folder are used before online sources.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Defaults.Toggle(key: .lyricsAutoSaveToLocalFolder) {
                    Text("Auto-save lyrics to local folder")
                }
                Defaults.Toggle(key: .lyricsAutoSaveBesideTrack) {
                    Text("Auto-save .lrc beside track")
                }
                Defaults.Toggle(key: .lyricsAutoEmbedTag) {
                    Text("Auto-write lyrics to audio tag")
                }
                Button("Save current lyrics to local folder") {
                    LyricsExporter.showResultAlert(
                        LyricsExporter.saveToLocalFolder().map { "已保存到 \($0.path)" },
                        title: "保存歌词")
                }
                .disabled(localFolderName.isEmpty || LyricsManager.shared.lyrics == nil)
                Button("Reveal backups folder") { LyricsExporter.revealBackupsFolder() }
            } header: {
                Text("Export lyrics")
            } footer: {
                Text("Also available from the menu bar (歌词) and right-click on the desktop lyrics window: save as .lrc, or write into the current audio file's tags (mp3 / m4a / flac, local Music.app files only).")
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack(spacing: 8) {
                    TextField("Song title", text: $manualTitle)
                    TextField("Artist", text: $manualArtist)
                    Button(L.t("搜索", "Search")) { runManualSearch() }
                        .disabled(lyricsManager.isSearchingCandidates)
                    Button(L.t("当前歌曲", "Current")) { prefillManualFromCurrent(force: true) }
                }
                if lyricsManager.isSearchingCandidates {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(L.t("搜索中…", "Searching…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let manualHint {
                    Text(manualHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(lyricsManager.searchResults) { c in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.lyrics.idTags[.title] ?? "—")
                                .fontWeight(.medium)
                            Text(c.lyrics.idTags[.artist] ?? "—")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(c.source) · \(c.lyrics.lines.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Use") { lyricsManager.apply(c) }
                    }
                }
            } header: {
                Text("Manual search")
            } footer: {
                Text("Search lyrics online and pick one to apply to the current song.")
                    .foregroundStyle(.secondary)
            }
            .onAppear { prefillManualFromCurrent(force: false) }
            .onChange(of: lyricsManager.isSearchingCandidates) { _, searching in
                if !searching && lyricsManager.searchResults.isEmpty && !manualTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                    manualHint = L.t("没有找到匹配的歌词——可多勾选几个歌词来源，或换个关键词再搜。",
                                     "No lyrics found — enable more sources or try another keyword.")
                }
            }
            .onChange(of: lyricsManager.searchResults.count) { _, count in
                if count > 0 { manualHint = nil }
            }

            Section {
                Defaults.Toggle(key: .lyricsDesktopEnabled) {
                    Text("Desktop lyrics window")
                }
                Picker("Desktop lyrics font size", selection: $desktopFontSize) {
                    Text("18").tag(18.0)
                    Text("24").tag(24.0)
                    Text("30").tag(30.0)
                    Text("36").tag(36.0)
                }
                Defaults.Toggle(key: .lyricsDesktopShowNext) {
                    Text("Show next line")
                }
                Defaults.Toggle(key: .lyricsDesktopShowTranslation) {
                    Text("Show translation line")
                }
                Stepper(value: $lyricsOffsetMs, in: -5000...5000, step: 50) {
                    Text("Lyrics offset: \(lyricsOffsetMs) ms")
                }
                Button("Reset offset") { lyricsOffsetMs = 0 }
                Defaults.Toggle(key: .lyricsDesktopMouseHide) {
                    Text("Hide when mouse passes")
                }
                Defaults.Toggle(key: .lyricsDesktopHideInScreenShot) {
                    Text("Hide from screen recording")
                }
                Defaults.Toggle(key: .lyricsDesktopHideOnPause) {
                    Text(L.t("暂停时隐藏", "Hide when paused"))
                }
                Defaults.Toggle(key: .lyricsDesktopClickThrough) {
                    Text(L.t("锁定桌面歌词（点击穿透）", "Lock desktop lyrics (click-through)"))
                }
                Defaults.Toggle(key: .lyricsDesktopSingleLine) {
                    Text(L.t("单行模式", "Single-line mode"))
                }
                Defaults.Toggle(key: .lyricsDesktopVertical) {
                    Text(L.t("竖排模式", "Vertical mode"))
                }
                Defaults.Toggle(key: .lyricsDesktopFurigana) {
                    Text(L.t("日文注音", "Japanese furigana"))
                }
                Defaults.Toggle(key: .lyricsFollowPlayer) {
                    Text(L.t("跟随播放器自动启停", "Follow player (auto on/off)"))
                }
                Defaults.Toggle(key: .lyricsTouchBarEnabled) {
                    Text(L.t("Touch Bar 歌词", "Touch Bar lyrics"))
                }
                Button("Reset position") {
                    DesktopLyricsWindowController.shared.resetPosition()
                }
                Button(L.t("恢复映匣风格外观", "Reset to Yingxia style")) {
                    desktopFontSize = 30
                    showNext = true
                    showTranslation = false
                    fontDesign = "default"
                    colorHex = "#FFFFFF"
                    outline = false
                    opacity = 1
                    showBackground = false
                    glow = false
                    progressColorHex = ""
                    shadowColorHex = "#000000"
                    mouseHide = false
                    singleLine = false
                    vertical = false
                    furigana = false
                    hideOnPause = true
                }
                .help(L.t("白色粗体当前行 + 下一行、透明底、无描边无发光、暂停 1.5 秒隐藏（与映匣桌面歌词一致）",
                          "White bold current line + next line, transparent background, no outline/glow, hide 1.5s after pause (matches Yingxia floating lyrics)"))
            } header: {
                Text("Desktop lyrics")
            } footer: {
                Text("A floating karaoke lyrics bar on the desktop: drag to move, the current line fills as it plays.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Font", selection: $fontDesign) {
                    Text("System").tag("default")
                    Text("Rounded").tag("rounded")
                    Text("Serif").tag("serif")
                    Text("Monospaced").tag("monospaced")
                    Text("Kaiti").tag("kaiti")
                }
                ColorPicker("Text color", selection: Binding(
                    get: { Color(hexString: colorHex) ?? .white },
                    set: { colorHex = $0.hexString ?? "#FFFFFF" }
                ))
                Defaults.Toggle(key: .lyricsDesktopOutline) {
                    Text("Text outline")
                }
                Defaults.Toggle(key: .lyricsDesktopGlow) {
                    Text(L.t("文字发光", "Text glow"))
                }
                Slider(value: $opacity, in: 0.3...1.0) {
                    Text("Opacity: \(Int(opacity * 100))%")
                }
                Defaults.Toggle(key: .lyricsDesktopBackground) {
                    Text("Background capsule")
                }
                ColorPicker(L.t("进度/高亮色", "Progress color"), selection: Binding(
                    get: { Color(hexString: progressColorHex) ?? .white },
                    set: { progressColorHex = $0.hexString ?? "#FFFFFF" }
                ))
                Button(L.t("恢复进度色自动", "Reset progress color")) { progressColorHex = "" }
                ColorPicker(L.t("描边/阴影色", "Outline / shadow color"), selection: Binding(
                    get: { Color(hexString: shadowColorHex) ?? .black },
                    set: { shadowColorHex = $0.hexString ?? "#000000" }
                ))
            } header: {
                Text("Desktop lyrics appearance")
            }

            Section {
                HStack {
                    Text("Cached lyrics: \(cacheCount)")
                    Spacer()
                    Button("Clear cache") {
                        LyricsManager.clearDiskCache()
                        cacheCount = LyricsManager.diskCacheCount()
                    }
                }
            } header: {
                Text("Lyrics cache")
            }

            Section {
                Defaults.Toggle(key: .lyricsMenuBarEnabled) {
                    Text(L.t("显示菜单栏歌词", "Show lyrics in menu bar"))
                }
                Defaults.Toggle(key: .lyricsMenuBarMergeWithIcon) {
                    Text(L.t("合并到菜单栏图标", "Merge with menu bar icon"))
                }
                Button(L.t("歌词列表…", "Lyrics list…")) { LyricsListWindowController.shared.show() }
                Button(L.t("标记当前歌词为错误", "Mark current lyrics as wrong")) {
                    lyricsManager.markCurrentWrong()
                }
                .disabled(lyricsManager.lyrics == nil)
            } header: {
                Text(L.t("菜单栏与歌词列表", "Menu bar & list"))
            } footer: {
                Text(L.t("歌词列表：当前行高亮、双击某行跳转到该时间；菜单栏歌词可单独显示或合并进菜单栏图标。",
                         "Lyrics list: current line highlighted, double-click a line to seek. Menu bar lyrics can sit on its own or merge into the menu bar icon."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker(L.t("中文转换", "Chinese conversion"), selection: $chineseConvert) {
                    Text(L.t("不转换", "Off")).tag("none")
                    Text(L.t("转为简体", "Simplified")).tag("simplified")
                    Text(L.t("转为正体", "Traditional")).tag("traditional")
                }
                Defaults.Toggle(key: .lyricsFilterEnabled) {
                    Text(L.t("启用歌词行过滤", "Filter lyric lines"))
                }
                if filterEnabled {
                    TextField(L.t("每行一条规则；/ 开头为正则", "One rule per line; start with / for regex"),
                              text: $filterRules, axis: .vertical)
                        .lineLimit(2...5)
                        .font(.system(size: 12, design: .monospaced))
                }
            } header: {
                Text(L.t("文字处理", "Text processing"))
            } footer: {
                Text(L.t("匹配规则的歌词行会被隐藏（不删原文）。", "Lines matching a rule are hidden (original kept)."))
                    .foregroundStyle(.secondary)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Lyrics")
        .onAppear { cacheCount = LyricsManager.diskCacheCount() }
    }

    private func chooseLocalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L.t("选择", "Choose")
        if panel.runModal() == .OK, let url = panel.url {
            if let data = try? url.bookmarkData(
                options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                Defaults[.lyricsLocalFolderBookmark] = data
                Defaults[.lyricsLocalFolderName] = url.lastPathComponent
            }
        }
    }

    private func clearLocalFolder() {
        Defaults[.lyricsLocalFolderBookmark] = Data()
        Defaults[.lyricsLocalFolderName] = ""
    }
}

struct CalendarSettings: View {
    @ObservedObject private var calendarManager = CalendarManager.shared
    @Default(.showCalendar) var showCalendar: Bool
    @Default(.hideCompletedReminders) var hideCompletedReminders
    @Default(.hideAllDayEvents) var hideAllDayEvents
    @Default(.autoScrollToNextEvent) var autoScrollToNextEvent

    var body: some View {
        Form {
            Defaults.Toggle(key: .showCalendar) {
                Text("Show calendar")
            }
            Defaults.Toggle(key: .hideCompletedReminders) {
                Text("Hide completed reminders")
            }
            Defaults.Toggle(key: .hideAllDayEvents) {
                Text("Hide all-day events")
            }
            Defaults.Toggle(key: .autoScrollToNextEvent) {
                Text("Auto-scroll to next event")
            }
            Defaults.Toggle(key: .showFullEventTitles) {
                Text("Always show full event titles")
            }
            Section(header: Text("Calendars")) {
                if calendarManager.calendarAuthorizationStatus != .fullAccess {
                    Text("Calendar access is denied. Please enable it in System Settings.")
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .padding()
                    Button("Open Calendar Settings") {
                        if let settingsURL = URL(
                            string:
                                "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
                        ) {
                            NSWorkspace.shared.open(settingsURL)
                        }
                    }
                } else {
                    List {
                        ForEach(calendarManager.eventCalendars, id: \.id) { calendar in
                            Toggle(
                                isOn: Binding(
                                    get: { calendarManager.getCalendarSelected(calendar) },
                                    set: { isSelected in
                                        Task {
                                            await calendarManager.setCalendarSelected(
                                                calendar, isSelected: isSelected)
                                        }
                                    }
                                )
                            ) {
                                Text(calendar.title)
                            }
                            .accentColor(lighterColor(from: calendar.color))
                            .disabled(!showCalendar)
                        }
                    }
                }
            }
            Section(header: Text("Reminders")) {
                if calendarManager.reminderAuthorizationStatus != .fullAccess {
                    Text("Reminder access is denied. Please enable it in System Settings.")
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .padding()
                    Button("Open Reminder Settings") {
                        if let settingsURL = URL(
                            string:
                                "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders"
                        ) {
                            NSWorkspace.shared.open(settingsURL)
                        }
                    }
                } else {
                    List {
                        ForEach(calendarManager.reminderLists, id: \.id) { calendar in
                            Toggle(
                                isOn: Binding(
                                    get: { calendarManager.getCalendarSelected(calendar) },
                                    set: { isSelected in
                                        Task {
                                            await calendarManager.setCalendarSelected(
                                                calendar, isSelected: isSelected)
                                        }
                                    }
                                )
                            ) {
                                Text(calendar.title)
                            }
                            .accentColor(lighterColor(from: calendar.color))
                            .disabled(!showCalendar)
                        }
                    }
                }
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Calendar")
        .onAppear {
            Task {
                await calendarManager.checkCalendarAuthorization()
                await calendarManager.checkReminderAuthorization()
            }
        }
    }
}

func lighterColor(from nsColor: NSColor, amount: CGFloat = 0.14) -> Color {
    let srgb = nsColor.usingColorSpace(.sRGB) ?? nsColor
    var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0,0,0,0)
    srgb.getRed(&r, green: &g, blue: &b, alpha: &a)

    func lighten(_ c: CGFloat) -> CGFloat {
        let increased = c + (1.0 - c) * amount
        return min(max(increased, 0), 1)
    }

    let nr = lighten(r)
    let ng = lighten(g)
    let nb = lighten(b)

    return Color(red: Double(nr), green: Double(ng), blue: Double(nb), opacity: Double(a))
}

struct About: View {
    @State private var showBuildNumber: Bool = false
    let updaterController: SPUStandardUpdaterController
    @Environment(\.openWindow) var openWindow
    var body: some View {
        VStack {
            Form {
                Section {
                    HStack {
                        Text("Release name")
                        Spacer()
                        Text(Defaults[.releaseName])
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Version")
                        Spacer()
                        if showBuildNumber {
                            Text("(\(Bundle.main.buildVersionNumber ?? ""))")
                                .foregroundStyle(.secondary)
                        }
                        Text(Bundle.main.releaseVersionNumber ?? "unknown")
                            .foregroundStyle(.secondary)
                    }
                    .onTapGesture {
                        withAnimation {
                            showBuildNumber.toggle()
                        }
                    }
                } header: {
                    Text("Version info")
                }

                UpdaterSettingsView(updater: updaterController.updater)

                HStack(spacing: 30) {
                    Spacer(minLength: 0)
                    Button {
                        if let url = URL(string: "https://github.com/zlizpro/eaves-sparrow") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        VStack(spacing: 5) {
                            Image("Github")
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 18)
                            Text("GitHub")
                        }
                        .contentShape(Rectangle())
                    }
                    Spacer(minLength: 0)
                }
                .buttonStyle(PlainButtonStyle())
            }
            VStack(spacing: 0) {
                Divider()
                Text("Made with 🫶🏻 by the 檐雀 team")
                    .foregroundStyle(.secondary)
                    .padding(.top, 5)
                    .padding(.bottom, 7)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .toolbar {
            //            Button("Welcome window") {
            //                openWindow(id: "onboarding")
            //            }
            //            .controlSize(.extraLarge)
            CheckForUpdatesView(updater: updaterController.updater)
        }
        .navigationTitle("About")
    }
}

struct Shelf: View {
    
    @Default(.shelfTapToOpen) var shelfTapToOpen: Bool
    @Default(.quickShareProvider) var quickShareProvider
    @Default(.expandedDragDetection) var expandedDragDetection: Bool
    @StateObject private var quickShareService = QuickShareService.shared

    private var selectedProvider: QuickShareProvider? {
        quickShareService.availableProviders.first(where: { $0.id == quickShareProvider })
    }
    
    init() {
        Task { await QuickShareService.shared.discoverAvailableProviders() }
    }
    
    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .eavesparrowShelf) {
                    Text("Enable shelf")
                }
                Defaults.Toggle(key: .openShelfByDefault) {
                    Text("Open shelf by default if items are present")
                }
                Defaults.Toggle(key: .expandedDragDetection) {
                    Text("Expanded drag detection area")
                }
                .onChange(of: expandedDragDetection) {
                    NotificationCenter.default.post(
                        name: Notification.Name.expandedDragDetectionChanged,
                        object: nil
                    )
                }
                Defaults.Toggle(key: .copyOnDrag) {
                    Text("Copy items on drag")
                }
                Defaults.Toggle(key: .autoRemoveShelfItems) {
                    Text("Remove from shelf after dragging")
                }

            } header: {
                HStack {
                    Text("General")
                }
            }
            
            Section {
                Picker("Quick Share Service", selection: $quickShareProvider) {
                    ForEach(quickShareService.availableProviders, id: \.id) { provider in
                        HStack {
                            Group {
                                if let imgData = provider.imageData, let nsImg = NSImage(data: imgData) {
                                    Image(nsImage: nsImg)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                } else {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                            .frame(width: 16, height: 16)
                            .foregroundColor(.accentColor)
                            Text(provider.id)
                        }
                        .tag(provider.id)
                    }
                }
                .pickerStyle(.menu)
                
                if let selectedProvider = selectedProvider {
                    HStack {
                        Group {
                            if let imgData = selectedProvider.imageData, let nsImg = NSImage(data: imgData) {
                                Image(nsImage: nsImg)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                        .frame(width: 16, height: 16)
                        .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Currently selected: \(selectedProvider.id)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("Files dropped on the shelf will be shared via this service")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                // Providers are always enabled; user can pick default service above.
                
            } header: {
                HStack {
                    Text("Quick Share")
                }
            } footer: {
                Text("Choose which service to use when sharing files from the shelf. Click the shelf button to select files, or drag files onto it to share immediately.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Shelf")
    }
}

//struct Extensions: View {
//    @State private var effectTrigger: Bool = false
//    var body: some View {
//        Form {
//            Section {
//                List {
//                    ForEach(extensionManager.installedExtensions.indices, id: \.self) { index in
//                        let item = extensionManager.installedExtensions[index]
//                        HStack {
//                            AppIcon(for: item.bundleIdentifier)
//                                .resizable()
//                                .frame(width: 24, height: 24)
//                            Text(item.name)
//                            ListItemPopover {
//                                Text("Description")
//                            }
//                            Spacer(minLength: 0)
//                            HStack(spacing: 6) {
//                                Circle()
//                                    .frame(width: 6, height: 6)
//                                    .foregroundColor(
//                                        isExtensionRunning(item.bundleIdentifier)
//                                            ? .green : item.status == .disabled ? .gray : .red
//                                    )
//                                    .conditionalModifier(isExtensionRunning(item.bundleIdentifier))
//                                { view in
//                                    view
//                                        .shadow(color: .green, radius: 3)
//                                }
//                                Text(
//                                    isExtensionRunning(item.bundleIdentifier)
//                                        ? "Running"
//                                        : item.status == .disabled ? "Disabled" : "Stopped"
//                                )
//                                .contentTransition(.numericText())
//                                .foregroundStyle(.secondary)
//                                .font(.footnote)
//                            }
//                            .frame(width: 60, alignment: .leading)
//
//                            Menu(
//                                content: {
//                                    Button("Restart") {
//                                        let ws = NSWorkspace.shared
//
//                                        if let ext = ws.runningApplications.first(where: {
//                                            $0.bundleIdentifier == item.bundleIdentifier
//                                        }) {
//                                            ext.terminate()
//                                        }
//
//                                        if let appURL = ws.urlForApplication(
//                                            withBundleIdentifier: item.bundleIdentifier)
//                                        {
//                                            ws.openApplication(
//                                                at: appURL, configuration: .init(),
//                                                completionHandler: nil)
//                                        }
//                                    }
//                                    .keyboardShortcut("R", modifiers: .command)
//                                    Button("Disable") {
//                                        if let ext = NSWorkspace.shared.runningApplications.first(
//                                            where: { $0.bundleIdentifier == item.bundleIdentifier })
//                                        {
//                                            ext.terminate()
//                                        }
//                                        extensionManager.installedExtensions[index].status =
//                                            .disabled
//                                    }
//                                    .keyboardShortcut("D", modifiers: .command)
//                                    Divider()
//                                    Button("Uninstall", role: .destructive) {
//                                        //
//                                    }
//                                },
//                                label: {
//                                    Image(systemName: "ellipsis.circle")
//                                        .foregroundStyle(.secondary)
//                                }
//                            )
//                            .controlSize(.regular)
//                        }
//                        .buttonStyle(PlainButtonStyle())
//                        .padding(.vertical, 5)
//                    }
//                }
//                .frame(minHeight: 120)
//                .actionBar {
//                    Button {
//                    } label: {
//                        HStack(spacing: 3) {
//                            Image(systemName: "plus")
//                            Text("Add manually")
//                        }
//                        .foregroundStyle(.secondary)
//                    }
//                    .disabled(true)
//                    Spacer()
//                    Button {
//                        withAnimation(.linear(duration: 1)) {
//                            effectTrigger.toggle()
//                        } completion: {
//                            effectTrigger.toggle()
//                        }
//                        extensionManager.checkIfExtensionsAreInstalled()
//                    } label: {
//                        HStack(spacing: 3) {
//                            Image(systemName: "arrow.triangle.2.circlepath")
//                                .rotationEffect(effectTrigger ? .degrees(360) : .zero)
//                        }
//                        .foregroundStyle(.secondary)
//                    }
//                }
//                .controlSize(.small)
//                .buttonStyle(PlainButtonStyle())
//                .overlay {
//                    if extensionManager.installedExtensions.isEmpty {
//                        Text("No extension installed")
//                            .foregroundStyle(Color(.secondaryLabelColor))
//                            .padding(.bottom, 22)
//                    }
//                }
//            } header: {
//                HStack(spacing: 0) {
//                    Text("Installed extensions")
//                    if !extensionManager.installedExtensions.isEmpty {
//                        Text(" – \(extensionManager.installedExtensions.count)")
//                            .foregroundStyle(.secondary)
//                    }
//                }
//            }
//        }
//        .accentColor(.effectiveAccent)
//        .navigationTitle("Extensions")
//        // TipsView()
//        // .padding(.horizontal, 19)
//    }
//}

struct Appearance: View {
    @ObservedObject var coordinator = EavesSparrowViewCoordinator.shared
    @Default(.sliderColor) var sliderColor
    @Default(.appTheme) var appTheme

    let icons: [String] = ["logo2"]
    @State private var selectedIcon: String = "logo2"
    var body: some View {
        Form {
            Section {
                Picker(L.t("主题", "Theme"), selection: $appTheme) {
                    Text(L.t("跟随系统", "Follow System")).tag("system")
                    Text(L.t("浅色", "Light")).tag("light")
                    Text(L.t("深色", "Dark")).tag("dark")
                }
                .pickerStyle(.segmented)
                .onChange(of: appTheme) { newValue in
                    AppTheme.apply(newValue)
                }
                Text(L.t("跟随系统时随 macOS 的浅色/深色外观自动切换。", "Follow System switches with the macOS Light/Dark appearance."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text(L.t("主题", "Theme"))
            }

            Section {
                Toggle("Always show tabs", isOn: $coordinator.alwaysShowTabs)
                Defaults.Toggle(key: .settingsIconInNotch) {
                    Text("Show settings icon in notch")
                }

            } header: {
                Text("General")
            }

            Section {
                Defaults.Toggle(key: .coloredSpectrogram) {
                    Text("Colored spectrogram")
                }
                Defaults
                    .Toggle("Player tinting", key: .playerColorTinting)
                Defaults.Toggle(key: .lightingEffect) {
                    Text("Enable blur effect behind album art")
                }
                Picker("Slider color", selection: $sliderColor) {
                    ForEach(SliderColorEnum.allCases, id: \.self) { option in
                        Text(option.rawValue)
                    }
                }
            } header: {
                Text("Media")
            }

            Section {
                Defaults.Toggle(key: .showNotHumanFace) {
                    Text("Show cool face animation while inactive")
                }
            } header: {
                HStack {
                    Text("Additional features")
                }
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Appearance")
    }

}

struct Advanced: View {
    @Default(.useCustomAccentColor) var useCustomAccentColor
    @Default(.customAccentColorData) var customAccentColorData
    @Default(.extendHoverArea) var extendHoverArea
    @Default(.showOnLockScreen) var showOnLockScreen
    @Default(.hideFromScreenRecording) var hideFromScreenRecording
    
    @State private var customAccentColor: Color = .accentColor
    @State private var selectedPresetColor: PresetAccentColor? = nil
    let icons: [String] = ["logo2"]
    @State private var selectedIcon: String = "logo2"
    
    // macOS accent colors
    enum PresetAccentColor: String, CaseIterable, Identifiable {
        case blue = "Blue"
        case purple = "Purple"
        case pink = "Pink"
        case red = "Red"
        case orange = "Orange"
        case yellow = "Yellow"
        case green = "Green"
        case graphite = "Graphite"
        
        var id: String { self.rawValue }
        
        var color: Color {
            switch self {
            case .blue: return Color(red: 0.0, green: 0.478, blue: 1.0)
            case .purple: return Color(red: 0.686, green: 0.322, blue: 0.871)
            case .pink: return Color(red: 1.0, green: 0.176, blue: 0.333)
            case .red: return Color(red: 1.0, green: 0.271, blue: 0.227)
            case .orange: return Color(red: 1.0, green: 0.584, blue: 0.0)
            case .yellow: return Color(red: 1.0, green: 0.8, blue: 0.0)
            case .green: return Color(red: 0.4, green: 0.824, blue: 0.176)
            case .graphite: return Color(red: 0.557, green: 0.557, blue: 0.576)
            }
        }
    }
    
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    // Toggle between system and custom
                    Picker("Accent color", selection: $useCustomAccentColor) {
                        Text("System").tag(false)
                        Text("Custom").tag(true)
                    }
                    .pickerStyle(.segmented)
                    
                    if !useCustomAccentColor {
                        // System accent info
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                AccentCircleButton(
                                    isSelected: true,
                                    color: .accentColor,
                                    isSystemDefault: true
                                ) {}
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Using System Accent")
                                        .font(.body)
                                    Text("Your macOS system accent color")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                    } else {
                        // Custom color options
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Color Presets")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                            
                            HStack(spacing: 12) {
                                ForEach(PresetAccentColor.allCases) { preset in
                                    AccentCircleButton(
                                        isSelected: selectedPresetColor == preset,
                                        color: preset.color,
                                        isMulticolor: false
                                    ) {
                                        selectedPresetColor = preset
                                        customAccentColor = preset.color
                                        saveCustomColor(preset.color)
                                        forceUiUpdate()
                                    }
                                }
                                Spacer()
                            }
                            
                            Divider()
                                .padding(.vertical, 4)
                            
                            // Custom color picker
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Pick a Color")
                                        .font(.body)
                                    Text("Choose any color")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                
                                Spacer()
                                
                                ColorPicker(selection: Binding(
                                    get: { customAccentColor },
                                    set: { newColor in
                                        customAccentColor = newColor
                                        selectedPresetColor = nil
                                        saveCustomColor(newColor)
                                        forceUiUpdate()
                                    }
                                ), supportsOpacity: false) {
                                    ZStack {
                                        Circle()
                                            .fill(customAccentColor)
                                            .frame(width: 32, height: 32)
                                        
                                        if selectedPresetColor == nil {
                                            Circle()
                                                .strokeBorder(.primary.opacity(0.3), lineWidth: 2)
                                                .frame(width: 32, height: 32)
                                        }
                                    }
                                }
                                .labelsHidden()
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Accent color")
            } footer: {
                Text("Choose between your system accent color or customize it with your own selection.")
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            .onAppear {
                initializeAccentColorState()
            }
            
            Section {
                Defaults.Toggle(key: .enableShadow) {
                    Text("Enable window shadow")
                }
                Defaults.Toggle(key: .cornerRadiusScaling) {
                    Text("Corner radius scaling")
                }
            } header: {
                Text("Window Appearance")
            }
            
            Section {
                HStack {
                    ForEach(icons, id: \.self) { icon in
                        Spacer()
                        VStack {
                            Image(icon)
                                .resizable()
                                .frame(width: 80, height: 80)
                                .background(
                                    RoundedRectangle(cornerRadius: 20, style: .circular)
                                        .strokeBorder(
                                            icon == selectedIcon ? Color.effectiveAccent : .clear,
                                            lineWidth: 2.5
                                        )
                                )

                            Text("Default")
                                .fontWeight(.medium)
                                .font(.caption)
                                .foregroundStyle(icon == selectedIcon ? .white : .secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(icon == selectedIcon ? Color.effectiveAccent : .clear)
                                )
                        }
                        .onTapGesture {
                            withAnimation {
                                selectedIcon = icon
                            }
                            NSApp.applicationIconImage = NSImage(named: icon)
                        }
                        Spacer()
                    }
                }
                .disabled(true)
            } header: {
                HStack {
                    Text("App icon")
                    customBadge(text: "Coming soon")
                }
            }
            
            Section {
                Defaults.Toggle(key: .extendHoverArea) {
                    Text("Extend hover area")
                }
                Defaults.Toggle(key: .hideTitleBar) {
                    Text("Hide title bar")
                }
                Defaults.Toggle(key: .showOnLockScreen) {
                    Text("Show notch on lock screen")
                }
                Defaults.Toggle(key: .hideFromScreenRecording) {
                    Text("Hide from screen recording")
                }
            } header: {
                Text("Window Behavior")
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Advanced")
        .onAppear {
            loadCustomColor()
        }
    }
    
    private func forceUiUpdate() {
        // Force refresh the UI
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Notification.Name("AccentColorChanged"), object: nil)
        }
    }
    
    private func saveCustomColor(_ color: Color) {
        let nsColor = NSColor(color)
        if let colorData = try? NSKeyedArchiver.archivedData(withRootObject: nsColor, requiringSecureCoding: false) {
            Defaults[.customAccentColorData] = colorData
            forceUiUpdate()
        }
    }
    
    private func loadCustomColor() {
        if let colorData = Defaults[.customAccentColorData],
           let nsColor = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: colorData) {
            customAccentColor = Color(nsColor: nsColor)
            
            // Check if loaded color matches a preset
            selectedPresetColor = nil
            for preset in PresetAccentColor.allCases {
                if colorsAreEqual(Color(nsColor: nsColor), preset.color) {
                    selectedPresetColor = preset
                    break
                }
            }
        }
    }
    
    private func colorsAreEqual(_ color1: Color, _ color2: Color) -> Bool {
        let nsColor1 = NSColor(color1).usingColorSpace(.sRGB) ?? NSColor(color1)
        let nsColor2 = NSColor(color2).usingColorSpace(.sRGB) ?? NSColor(color2)
        
        return abs(nsColor1.redComponent - nsColor2.redComponent) < 0.01 &&
               abs(nsColor1.greenComponent - nsColor2.greenComponent) < 0.01 &&
               abs(nsColor1.blueComponent - nsColor2.blueComponent) < 0.01
    }
    
    private func initializeAccentColorState() {
        if !useCustomAccentColor {
            selectedPresetColor = nil // Multicolor is selected when useCustomAccentColor is false
        } else {
            loadCustomColor()
        }
    }
}

// MARK: - Accent Circle Button Component
struct AccentCircleButton: View {
    let isSelected: Bool
    let color: Color
    var isSystemDefault: Bool = false
    var isMulticolor: Bool = false
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            ZStack {
                // Color circle
                Circle()
                    .fill(color)
                    .frame(width: 32, height: 32)
                
                // Subtle border
                Circle()
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                    .frame(width: 32, height: 32)
                
                // Apple-style highlight ring around the middle when selected
                if isSelected {
                    Circle()
                        .strokeBorder(
                            Color.white.opacity(0.5),
                            lineWidth: 2
                        )
                        .frame(width: 28, height: 28)
                }
            }
        }
        .buttonStyle(.plain)
        .help(isSystemDefault ? "Use your macOS system accent color" : "")
    }
}

struct Shortcuts: View {
    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Toggle Notch Open:", name: .toggleNotchOpen)
                KeyboardShortcuts.Recorder("Toggle Sneak Peek:", name: .toggleSneakPeek)
            } header: {
                Text("Notch")
            } footer: {
                Text(
                    "Sneak Peek shows the media title and artist under the notch for a few seconds."
                )
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
                .font(.caption)
            }
            Section {
                KeyboardShortcuts.Recorder("Quick note:", name: .quickNote)
                KeyboardShortcuts.Recorder("New to-do:", name: .quickTodo)
                KeyboardShortcuts.Recorder("Clipboard history:", name: .clipboardHistory)
                FeatureMissingChip()
            } header: {
                Text("Quick capture")
            } footer: {
                Text("Quick note and New to-do open a small floating window (Return saves, Esc cancels). Clipboard history jumps to the clipboard tab in the notch.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            Section {
                KeyboardShortcuts.Recorder(L.t("显示/隐藏桌面歌词:", "Show/hide desktop lyrics:"), name: .lyricsToggleDesktop)
                KeyboardShortcuts.Recorder(L.t("歌词偏移 +100 ms:", "Lyrics offset +100 ms:"), name: .lyricsOffsetIncrease)
                KeyboardShortcuts.Recorder(L.t("歌词偏移 −100 ms:", "Lyrics offset −100 ms:"), name: .lyricsOffsetDecrease)
                KeyboardShortcuts.Recorder(L.t("搜索歌词:", "Search lyrics:"), name: .lyricsSearch)
            } header: {
                Text(L.t("歌词", "Lyrics"))
            } footer: {
                Text(L.t("「搜索歌词」打开搜索歌词窗口（歌曲/艺人 + 结果列表，双击应用）。",
                         "Search lyrics opens the Search Lyrics window (title/artist + results list, double-click to apply)."))
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Shortcuts")
    }
}

func proFeatureBadge() -> some View {
    Text("Upgrade to Pro")
        .foregroundStyle(Color(red: 0.545, green: 0.196, blue: 0.98))
        .font(.footnote.bold())
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 4).stroke(
                Color(red: 0.545, green: 0.196, blue: 0.98), lineWidth: 1))
}

func comingSoonTag() -> some View {
    Text("Coming soon")
        .foregroundStyle(.secondary)
        .font(.footnote.bold())
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(Color(nsColor: .secondarySystemFill))
        .clipShape(.capsule)
}

func customBadge(text: String) -> some View {
    Text(text)
        .foregroundStyle(.secondary)
        .font(.footnote.bold())
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(Color(nsColor: .secondarySystemFill))
        .clipShape(.capsule)
}

func warningBadge(_ text: String, _ description: String) -> some View {
    Section {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.yellow)
            VStack(alignment: .leading) {
                Text(text)
                    .font(.headline)
                Text(description)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}


// MARK: - [eavesparrow] 剪贴板设置

struct ClipboardSettings: View {
    @ObservedObject private var monitor = ClipboardMonitor.shared
    @Default(.clipboardCaptureEnabled) private var captureEnabled
    @Default(.clipboardCaptureImages) private var captureImages
    @Default(.clipboardCaptureFiles) private var captureFiles
    @Default(.clipboardMaxItems) private var maxItems
    @Default(.clipboardAutoPaste) private var autoPaste
    @Default(.clipboardSearchMode) private var searchMode
    @Default(.clipboardSortBy) private var sortBy
    @Default(.clipboardIgnoredApps) private var ignoredApps
    @Default(.clipboardOnlyListedApps) private var onlyListedApps
    @Default(.clipboardIgnoreRegexps) private var ignoreRegexps
    @Default(.clipboardIgnoreUniversal) private var ignoreUniversal

    @State private var newRegex = ""
    @State private var regexError: String?
    @State private var showConfirmClearAll = false

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .clipboardCaptureEnabled) {
                    Text("Record clipboard history")
                }
                Defaults.Toggle(key: .clipboardCaptureImages) {
                    Text("Capture images (Vision OCR makes screenshot text searchable)")
                }
                .disabled(!captureEnabled)
                Defaults.Toggle(key: .clipboardCaptureFiles) {
                    Text("Capture files")
                }
                .disabled(!captureEnabled)
                Button("Ignore next copy") { monitor.ignoreNextCopy() }
            } header: {
                Text("Capture")
            } footer: {
                Text("Polls the system pasteboard for text (keeps HTML/RTF formatting), images and copied files. Picking an item writes it back without re-capturing. \"Ignore next copy\" skips the next single pasteboard change.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Paste automatically after Enter", isOn: $autoPaste)
                Picker("Search mode", selection: $searchMode) {
                    Text("Exact").tag("exact")
                    Text("Fuzzy").tag("fuzzy")
                    Text("Regex").tag("regex")
                    Text("Mixed (exact, then fuzzy)").tag("mixed")
                }
                Picker("Sort order", selection: $sortBy) {
                    Text("Last used").tag("lastCopiedAt")
                    Text("First copied").tag("firstCopiedAt")
                    Text("Most copied").tag("copies")
                }
            } header: {
                Text("Behaviour")
            } footer: {
                Text("Clipboard tab keys: ↑↓ select · ↩ copy · ⌥↩ paste · ⌥⇧↩ paste as plain text · ⌥⌫ delete · ⌥P pin · ⌥1‑9 copy pinned item. Auto-paste needs Accessibility permission (Settings → Permissions).")
                    .foregroundStyle(.secondary)
            }

            Section {
                Defaults.Toggle(key: .clipboardIgnoreUniversal) {
                    Text("Ignore Universal Clipboard (iPhone / iPad copies)")
                }
                Toggle("Only record apps listed below (allow-list)", isOn: $onlyListedApps)
                if ignoredApps.isEmpty {
                    Text("No apps in the list yet.").foregroundStyle(.secondary).font(.caption)
                } else {
                    ForEach(ignoredApps, id: \.self) { bid in
                        HStack(spacing: 6) {
                            Text(appDisplayName(bid)).font(.system(size: 12))
                            Text(bid).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                            Spacer()
                            Button {
                                ignoredApps.removeAll { $0 == bid }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Menu("Add App…") {
                    ForEach(runningApps(), id: \.self) { b in
                        Button(appDisplayName(b)) {
                            if !ignoredApps.contains(b) { ignoredApps.append(b) }
                        }
                    }
                }
            } header: {
                Text("Ignored apps")
            } footer: {
                Text("Ignore-list mode skips copies from the listed apps; allow-list mode records only the listed apps.")
                    .foregroundStyle(.secondary)
            }

            Section {
                if ignoreRegexps.isEmpty {
                    Text("No ignore patterns.").foregroundStyle(.secondary).font(.caption)
                }
                ForEach(ignoreRegexps, id: \.self) { pat in
                    HStack(spacing: 6) {
                        Text(pat).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                        Spacer()
                        Button {
                            ignoreRegexps.removeAll { $0 == pat }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 6) {
                    TextField("Regular expression", text: $newRegex).font(.system(size: 11))
                    Button("Add") {
                        let p = newRegex.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !p.isEmpty else { return }
                        if (try? NSRegularExpression(pattern: p)) != nil {
                            ignoreRegexps.append(p)
                            newRegex = ""
                            regexError = nil
                        } else {
                            regexError = "Invalid regular expression"
                        }
                    }
                }
                if let e = regexError {
                    Text(e).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Ignore patterns")
            } footer: {
                Text("Copied text matching any of these regular expressions is not recorded (e.g. tokens, card numbers).")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("History limit", selection: $maxItems) {
                    Text("50 items").tag(50)
                    Text("100 items").tag(100)
                    Text("200 items").tag(200)
                    Text("500 items").tag(500)
                }
                LabeledContent("Items stored") {
                    Text("\(monitor.items.count)")
                }
            } header: {
                Text("History")
            } footer: {
                Text("Pinned items are never dropped when the limit is reached.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Clear history (pins kept)") { monitor.clearAll() }
                    .disabled(monitor.items.allSatisfy { $0.pinned })
                Button("Clear history including pinned…") { showConfirmClearAll = true }
                    .disabled(monitor.items.isEmpty)
                Button("Reveal storage folder") { NSWorkspace.shared.open(monitor.storageFolderURL) }
            } header: {
                Text("Storage")
            } footer: {
                Text("~/Library/Application Support/EavesSparrow/Clipboard")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Clipboard")
        .onChange(of: maxItems) { _, _ in monitor.pruneToLimit() }
        .alert("Clear all clipboard history?", isPresented: $showConfirmClearAll) {
            Button("Cancel", role: .cancel) {}
            Button("Clear All", role: .destructive) { monitor.clearAllIncludingPinned() }
        } message: {
            Text("Pinned items will be removed too. This cannot be undone.")
        }
    }

    private func runningApps() -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for a in NSWorkspace.shared.runningApplications {
            guard a.activationPolicy != .prohibited, let b = a.bundleIdentifier, !b.isEmpty else { continue }
            if seen.insert(b).inserted { out.append(b) }
        }
        return out.sorted()
    }

    private func appDisplayName(_ bid: String) -> String {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            return FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")
        }
        return bid
    }
}

// MARK: - [eavesparrow] 待办设置

struct TodoSettings: View {
    @ObservedObject private var todo = TodoManager.shared
    @Default(.todoDefaultReminder) private var defaultReminder
    @Default(.todoShowCompleted) private var showCompleted
    @Default(.todoCalendarSyncEnabled) private var calendarSync
    @State private var status: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .reminder)

    private var hasAccess: Bool {
        if #available(macOS 14.0, *) { return status == .fullAccess }
        return status == .authorized
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Label("Reminders access", systemImage: "checklist")
                    Spacer()
                    badge
                    if status == .notDetermined {
                        Button("Allow") {
                            Task {
                                await todo.requestAccessIfNeeded()
                                status = EKEventStore.authorizationStatus(for: .reminder)
                            }
                        }
                    } else if !hasAccess {
                        Button("Open Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("To-dos are stored in the system Reminders app and sync to your iPhone through iCloud.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Default reminder", selection: $defaultReminder) {
                    Text("None").tag("none")
                    Text("Today 18:00").tag("todayEvening")
                    Text("Tomorrow 9:00").tag("tomorrowMorning")
                    Text("Tomorrow 18:00").tag("tomorrowEvening")
                }
                Defaults.Toggle(key: .todoShowCompleted) {
                    Text("Show completed to-dos")
                }
            } header: {
                Text("New to-do")
            } footer: {
                Text("The default reminder is preselected in the quick add window (⌘⇧T). You can still type a time like “tomorrow 9:00” in the title.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Defaults.Toggle(key: .todoCalendarSyncEnabled) {
                    Text(L.t("同步到「檐雀待办」日历", "Sync to the 「檐雀待办」 calendar"))
                }
            } header: {
                Text(L.t("日历同步", "Calendar sync"))
            } footer: {
                Text(L.t("把有日期的待办同步到专属「檐雀待办」日历（60 天滚动；已完成 90 天内显示 ✓；与其它日历撞车会记日志）。需要日历权限。",
                         "Mirror dated to-dos into a dedicated calendar (60-day window; completed items marked ✓ for 90 days; overlaps written to the log). Requires Calendar access."))
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("To-dos loaded") {
                    Text("\(todo.items.count)")
                }
                Button("Refresh now") { Task { await todo.reload() } }
                Button("Open Reminders") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Reminders.app"))
                }
            } header: {
                Text("Data")
            }
        }
        .navigationTitle("Todo")
        .task {
            status = EKEventStore.authorizationStatus(for: .reminder)
            await todo.requestAccessIfNeeded()
            status = EKEventStore.authorizationStatus(for: .reminder)
        }
        .onChange(of: calendarSync) { _, _ in TodoCalendarSync.runIfEnabled() }
    }

    @ViewBuilder private var badge: some View {
        if hasAccess {
            Text("Allowed")
                .font(.caption)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().fill(Color.green.opacity(0.15)))
                .foregroundStyle(.green)
        } else if status == .notDetermined {
            Text("Not requested")
                .font(.caption)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().fill(Color.orange.opacity(0.15)))
                .foregroundStyle(.orange)
        } else {
            Text("Denied")
                .font(.caption)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().fill(Color.red.opacity(0.15)))
                .foregroundStyle(.red)
        }
    }
}

// MARK: - [eavesparrow] 记事设置

struct NotesSettings: View {
    @ObservedObject private var store = QuickNoteStore.shared
    @Default(.notesSyncToNotesApp) private var syncToNotes
    @Default(.notesFolderName) private var folderName
    @Default(.notesAIEnabled) private var aiEnabled
    @Default(.notesAIProvider) private var aiProvider
    @Default(.notesAIBaseURL) private var aiBaseURL
    @Default(.notesAIModel) private var aiModel
    @State private var apiKeyDraft = ""
    @State private var aiTestResult: String? = nil
    /// 本机 Ollama 模型列表（/api/tags）→ 本地引擎的「模型」行做成可换下拉
    @State private var ollamaModels: [String] = []

    private var unsyncedCount: Int { store.notes.filter { !$0.synced }.count }

    /// 引擎生效值（对齐 Pinemark：地址/模型输入框直接显示当前生效值，不是空白）
    private var effBaseURL: String {
        aiBaseURL.isEmpty ? (FeatureRuntime.defaultAIBase[aiProvider] ?? "") : aiBaseURL
    }
    private var effModel: String {
        aiModel.isEmpty ? (FeatureRuntime.defaultAIModel[aiProvider] ?? "") : aiModel
    }
    private var baseURLBinding: Binding<String> {
        Binding(get: { effBaseURL }, set: { aiBaseURL = $0 })
    }
    private var modelBinding: Binding<String> {
        Binding(get: { effModel }, set: { aiModel = $0 })
    }

    private var ollamaModelOptions: [String] {
        var list = ollamaModels
        let cur = effModel
        if !cur.isEmpty && !list.contains(cur) { list.insert(cur, at: 0) }
        return list
    }

    private func loadOllamaModels() {
        let base = effBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, let url = URL(string: base + "/api/tags") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = obj["models"] as? [[String: Any]] else { return }
            let names = arr.compactMap { $0["name"] as? String }.sorted()
            DispatchQueue.main.async { ollamaModels = names }
        }.resume()
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .notesSyncToNotesApp) {
                    Text("Sync quick notes to the Notes app")
                }
                HStack {
                    Text("Notes folder")
                    Spacer()
                    TextField("檐雀", text: $folderName)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 140)
                        .disabled(!syncToNotes)
                }
                LabeledContent("Unsynced") {
                    Text("\(unsyncedCount)")
                }
                if syncToNotes && unsyncedCount > 0 {
                    Button("Retry unsynced notes") { store.retryUnsynced() }
                }
            } header: {
                Text("Sync")
            } footer: {
                Text("Every quick note is saved locally and a copy is created in the Notes app folder above (requires Automation access to Notes).")
                    .foregroundStyle(.secondary)
            }

            // M3: AI 智能记事（F-02）—— 引擎下拉 / 地址 / 模型 / Key 金库 / 测试
            Section {
                Defaults.Toggle(key: .notesAIEnabled) {
                    Text(L.t("AI 智能记事", "AI smart notes"))
                }
                .disabled(false)
                Picker(L.t("提取引擎", "Extraction engine"), selection: $aiProvider) {
                    ForEach(FeatureRuntime.aiProviders, id: \.id) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                .pickerStyle(.menu)
                HStack {
                    Text(L.t("地址", "Base URL"))
                    Spacer()
                    TextField(FeatureRuntime.defaultAIBase[aiProvider] ?? "https://…", text: baseURLBinding)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 230)
                }
                HStack {
                    Text(L.t("模型", "Model"))
                    Spacer()
                    if aiProvider == "ollama" && !ollamaModels.isEmpty {
                        Picker("", selection: modelBinding) {
                            ForEach(ollamaModelOptions, id: \.self) { m in
                                Text(m).tag(m)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 220)
                        Button {
                            loadOllamaModels()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help(L.t("刷新本地模型列表", "Refresh local models"))
                    } else {
                        TextField(FeatureRuntime.defaultAIModel[aiProvider] ?? "", text: modelBinding)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 190)
                    }
                }
                if aiProvider != "ollama" {
                    HStack {
                        Text("API Key")
                        Spacer()
                        SecureField("sk-…", text: $apiKeyDraft)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 190)
                        Button(L.t("保存 Key", "Save key")) {
                            let saved = FeatureRuntime.shared.call(.featureNotes, [
                                "op": "set_api_key", "provider": aiProvider, "key": apiKeyDraft,
                            ])
                            aiTestResult = (saved?["ok"] as? Bool) == true
                                ? L.t("Key 已保存到钥匙串", "Key saved to Keychain")
                                : L.t("Key 保存失败", "Failed to save key")
                        }
                    }
                }
                HStack(spacing: 8) {
                    Button(L.t("测试", "Test")) {
                        aiTestResult = L.t("测试中…", "Testing…")
                        FeatureRuntime.shared.syncConfig(.featureNotes)
                        Task.detached(priority: .userInitiated) {
                            let res = FeatureRuntime.shared.call(.featureNotes, ["op": "ai_test"])
                            await MainActor.run {
                                if (res?["ok"] as? Bool) == true {
                                    aiTestResult = L.t("连接成功", "Connection OK") + (res?["title"].map { " · \($0)" } ?? "")
                                } else {
                                    aiTestResult = L.t("失败：", "Failed: ") + ((res?["msg"] as? String) ?? "unknown")
                                }
                            }
                        }
                    }
                    if let r = aiTestResult {
                        Text(r).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } header: {
                Text(L.t("AI 智能记事", "AI smart notes"))
            } footer: {
                Text(L.t("贴入消息或截图 → 提取 待办/时间 三键结果（记到待办）。截图 OCR 在本地完成；选云端引擎时才把文本发给对应 API。Key 存钥匙串；当前引擎默认模型：\(effModel)（\(effBaseURL)）。",
                         "Extract a task from pasted text or a screenshot. OCR runs on-device; the text is sent to the selected cloud API only when you choose one. API key is stored in Keychain; default model for this engine: \(effModel) (\(effBaseURL))."))
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Notes stored") {
                    Text("\(store.notes.count)")
                }
                Button("Open Notes") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Notes.app"))
                }
                Button("Reveal local storage folder") { NSWorkspace.shared.open(store.storageFolderURL) }
            } header: {
                Text("Data")
            } footer: {
                Text("~/Library/Application Support/EavesSparrow/Notes/notes.json")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Notes")
        .onChange(of: aiProvider) { _, _ in
            // 换引擎：地址/模型回落到该引擎默认值（输入框显示生效值），清掉上次的 Key 草稿与测试结果
            aiBaseURL = ""
            aiModel = ""
            apiKeyDraft = ""
            aiTestResult = nil
            if aiProvider == "ollama" { loadOllamaModels() }
        }
        .task {
            if aiProvider == "ollama" { loadOllamaModels() }
        }
    }
}

#Preview {
    HUD()
}

// MARK: - [eavesparrow] M3 插件页（F-04/F-05）：统一安装/更新/移除入口 + 启动自动安装开关

struct FeaturePluginsSettings: View {
    @ObservedObject private var installer = PluginInstaller.shared
    @Default(.featurePluginsAutoInstall) private var autoInstall

    private func desc(_ kind: PluginKind) -> String {
        switch kind {
        case .featureNotes: return L.t("快速记事 + AI 智能提取", "Quick notes + AI extraction")
        case .featureTodo: return L.t("系统提醒事项 + 日历同步", "System Reminders + calendar sync")
        case .featureClipboard: return L.t("剪贴板历史（本机）", "Clipboard history (local)")
        case .featureMessauto: return L.t("验证码（信息 / 邮件 / 通知中心）", "Verification codes (Messages / Mail / Notifications)")
        default: return ""
        }
    }

    var body: some View {
        Form {
            Section {
                ForEach(PluginKind.featureKinds, id: \.self) { kind in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title)
                            Text(desc(kind)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        pluginActions(kind)
                    }
                }
                Defaults.Toggle(key: .featurePluginsAutoInstall) {
                    Text(L.t("启动时自动安装缺失的功能插件", "Auto-install missing feature plugins at launch"))
                }
            } header: {
                Text(L.t("功能插件", "Feature plugins"))
            } footer: {
                Text(L.t("安装后对应功能出现在刘海页签与设置侧栏；数据仍保存在原位置。移除某个插件不会删除数据，也不会在启动时被自动装回（需要时在本行点「安装」即可）；其它未装插件仍会按上方开关自动安装。",
                         "Installed features appear in the notch tabs and settings sidebar. Data stays where it was. Removing a plugin keeps your data and won't be auto-reinstalled at launch (click Install on its row whenever you want it back); other missing plugins still follow the switch above."))
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach([PluginKind.libmpv, .castReceiver, .lvguoCore, .castplus, .live], id: \.self) { kind in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title)
                            Text(engineDesc(kind)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        engineActions(kind)
                    }
                }
            } header: {
                Text(L.t("引擎插件", "Engine plugins"))
            } footer: {
                Text(L.t("引擎插件在此统一安装、更新、移除；投屏/播放设置里的开关在启用时会自动下载对应插件。",
                         "Install, update or remove engine plugins here; toggles in Cast/Player settings auto-download the matching plugin when enabled."))
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(L.t("插件", "Plugins"))
        .task { await installer.checkForUpdates() }
    }

    private func engineDesc(_ kind: PluginKind) -> String {
        switch kind {
        case .libmpv: return L.t("内嵌播放器内核 · 约 26 MB", "Embedded player core · ~26 MB")
        case .castReceiver: return L.t("Google Cast 接收器 · 约 9 MB", "Google Cast receiver · ~9 MB")
        case .lvguoCore: return L.t("果多 TV 取流核心 · 约 4 MB", "GuoDuo TV core · ~4 MB")
        case .castplus: return L.t("华为 Cast+ 鸿蒙无线投屏（原生低延迟 + 反控）· 约 2.2 MB", "Huawei Cast+ HarmonyOS projection (native low latency + reverse control) · ~2.2 MB")
        case .live: return L.t("电视直播源发现 / 校验 · 约 0.3 MB", "Live TV source discovery / verification · ~0.3 MB")
        default: return ""
        }
    }

    @ViewBuilder private func engineActions(_ kind: PluginKind) -> some View {
        switch installer.state(kind) {
        case .downloading, .installing:
            ProgressView().controlSize(.small)
        case .failed(let msg):
            Text(msg).font(.caption).foregroundStyle(.red).lineLimit(1).frame(maxWidth: 200, alignment: .trailing)
            Button(L.t("重试", "Retry")) {
                installer.clearFailure(kind)
                Task { await installer.install(kind) }
            }
            .controlSize(.small)
        case .idle:
            if let v = installer.installed[kind] {
                if let newer = installer.outdated[kind] {
                    Button(L.t("更新到 ", "Update to ") + newer) { Task { await installer.install(kind) } }
                        .controlSize(.small)
                } else {
                    Text("v\(v)").foregroundStyle(.secondary).font(.caption)
                    Button(L.t("移除", "Remove")) { installer.uninstall(kind) }
                        .controlSize(.small)
                }
            } else {
                Button(L.t("安装", "Install")) { Task { await installer.install(kind) } }
                    .controlSize(.small)
            }
        }
    }

    @ViewBuilder private func pluginActions(_ kind: PluginKind) -> some View {
        switch installer.state(kind) {
        case .downloading, .installing:
            ProgressView().controlSize(.small)
        case .failed(let msg):
            Text(msg).font(.caption).foregroundStyle(.red).lineLimit(1).frame(maxWidth: 220, alignment: .trailing)
            Button(L.t("重试", "Retry")) {
                installer.clearFailure(kind)
                Task { await installer.install(kind) }
            }
        case .idle:
            if let v = installer.installed[kind] {
                if let newer = installer.outdated[kind] {
                    Button(L.t("更新到 ", "Update to ") + newer) { Task { await installer.install(kind) } }
                } else {
                    Text("v\(v)").foregroundStyle(.secondary)
                    Button(L.t("移除", "Remove")) {
                        var declined = Defaults[.featurePluginsDeclined]
                        if !declined.contains(kind.rawValue) { declined.append(kind.rawValue) }
                        Defaults[.featurePluginsDeclined] = declined
                        installer.uninstall(kind)
                    }
                }
            } else {
                if Defaults[.featurePluginsDeclined].contains(kind.rawValue) {
                    Text(L.t("已移除 · 不会自动装回", "Removed · won't auto-install"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(L.t("安装", "Install")) {
                    Defaults[.featurePluginsDeclined] = Defaults[.featurePluginsDeclined].filter { $0 != kind.rawValue }
                    Task { await installer.install(kind) }
                }
            }
        }
    }
}

// MARK: - [eavesparrow] T3.8 发现性剩余：首次引导横幅（F-08）+ 空状态 chip（F-09）；侧栏徽标 F-05 见 SettingsView.pluginsBadge

/// F-08 首次引导横幅：版本跳变后一次性显示在设置内容顶部；点一下进「插件」页，不重复弹
struct FeatureMigrationBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "puzzlepiece.extension.fill")
            Text(L.t("功能已插件化：设置 → 插件 一键安装/更新", "Features are now plugins: install or update them in Settings → Plugins"))
                .font(.system(size: 12, weight: .medium))
            Spacer(minLength: 8)
            Button(L.t("去插件页", "Open Plugins")) {
                NotificationCenter.default.post(name: SettingsView.switchTabNotification, object: "Plugins")
                FeatureOnboarding.dismiss()
            }
            .controlSize(.small)
            Button {
                FeatureOnboarding.dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Color.accentColor.opacity(0.12))
        .contentShape(Rectangle())
        .onTapGesture {
            NotificationCenter.default.post(name: SettingsView.switchTabNotification, object: "Plugins")
            FeatureOnboarding.dismiss()
        }
    }
}

/// F-09 空状态提示 chip：某功能插件未安装时显示一行弱提示；点击深链到「插件」页；装了整行消失
struct FeatureMissingChip: View {
    @ObservedObject private var installer = PluginInstaller.shared

    private var missing: [PluginKind] {
        let declined = Set(Defaults[.featurePluginsDeclined])
        return PluginKind.featureKinds.filter { installer.installed[$0] == nil && !declined.contains($0.rawValue) }
    }

    @ViewBuilder
    var body: some View {
        if !missing.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(missing, id: \.self) { kind in
                    Button {
                        NotificationCenter.default.post(name: SettingsView.switchTabNotification, object: "Plugins")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "puzzlepiece.extension")
                            Text(L.t("「\(kind.title)」功能未安装 · 去设置 → 插件安装",
                                     "“\(kind.title)” is not installed · Settings → Plugins"))
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
