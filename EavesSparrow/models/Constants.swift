//
//  Constants.swift
//  eavesparrow
//
//  Created by Richard Kunkli on 2024. 10. 17..
//

import SwiftUI
import Defaults

private let availableDirectories = FileManager
    .default
    .urls(for: .documentDirectory, in: .userDomainMask)
let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
let bundleIdentifier = Bundle.main.bundleIdentifier!
let appVersion = "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))"

let temporaryDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
let spacing: CGFloat = 16

enum CalendarSelectionState: Codable, Defaults.Serializable {
    case all
    case selected(Set<String>)
}

enum HideNotchOption: String, Defaults.Serializable {
    case always
    case nowPlayingOnly
    case never
}

// Define notification names at file scope
extension Notification.Name {
    static let mediaControllerChanged = Notification.Name("mediaControllerChanged")
}

// Media controller types for selection in settings
enum MediaControllerType: String, CaseIterable, Identifiable, Defaults.Serializable {
    case nowPlaying = "Now Playing"
    case appleMusic = "Apple Music"
    case spotify = "Spotify"
    case youtubeMusic = "YouTube Music"
    
    var id: String { self.rawValue }
}

// Sneak peek styles for selection in settings
enum SneakPeekStyle: String, CaseIterable, Identifiable, Defaults.Serializable {
    case standard = "Default"
    case inline = "Inline"
    
    var id: String { self.rawValue }
}

// Action to perform when Option (⌥) is held while pressing media keys
enum OptionKeyAction: String, CaseIterable, Identifiable, Defaults.Serializable {
    case openSettings = "Open System Settings"
    case showHUD = "Show HUD"
    case none = "No Action"

    var id: String { self.rawValue }
}

extension Defaults.Keys {
    // MARK: General
    static let menubarIcon = Key<Bool>("menubarIcon", default: true)
    /// 语言：system = 跟随系统；否则为语言代码（zh-Hans / en / ...）
    static let appLanguage = Key<String>("appLanguage", default: "system")
    /// 檐雀界面主题：system / light / dark
    static let appTheme = Key<String>("appTheme", default: "system")
    static let showOnAllDisplays = Key<Bool>("showOnAllDisplays", default: false)
    static let automaticallySwitchDisplay = Key<Bool>("automaticallySwitchDisplay", default: true)
    static let releaseName = Key<String>("releaseName", default: "檐雀 🐦")
    
    // MARK: Behavior
    static let minimumHoverDuration = Key<TimeInterval>("minimumHoverDuration", default: 0.3)
    static let enableHaptics = Key<Bool>("enableHaptics", default: true)
    static let openNotchOnHover = Key<Bool>("openNotchOnHover", default: true)
    static let extendHoverArea = Key<Bool>("extendHoverArea", default: false)
    static let notchHeightMode = Key<WindowHeightMode>(
        "notchHeightMode",
        default: WindowHeightMode.matchRealNotchSize
    )
    static let nonNotchHeightMode = Key<WindowHeightMode>(
        "nonNotchHeightMode",
        default: WindowHeightMode.matchMenuBar
    )
    static let nonNotchHeight = Key<CGFloat>("nonNotchHeight", default: 32)
    static let notchHeight = Key<CGFloat>("notchHeight", default: 32)
    //static let openLastTabByDefault = Key<Bool>("openLastTabByDefault", default: false)
    static let showOnLockScreen = Key<Bool>("showOnLockScreen", default: false)
    static let hideFromScreenRecording = Key<Bool>("hideFromScreenRecording", default: false)
    
    // MARK: Appearance
    static let showEmojis = Key<Bool>("showEmojis", default: false)
    //static let alwaysShowTabs = Key<Bool>("alwaysShowTabs", default: true)
    static let settingsIconInNotch = Key<Bool>("settingsIconInNotch", default: true)
    static let lightingEffect = Key<Bool>("lightingEffect", default: true)
    static let enableShadow = Key<Bool>("enableShadow", default: true)
    static let cornerRadiusScaling = Key<Bool>("cornerRadiusScaling", default: true)

    static let showNotHumanFace = Key<Bool>("showNotHumanFace", default: false)
    static let tileShowLabels = Key<Bool>("tileShowLabels", default: false)
    static let showCalendar = Key<Bool>("showCalendar", default: false)
    static let hideCompletedReminders = Key<Bool>("hideCompletedReminders", default: true)
    static let sliderColor = Key<SliderColorEnum>(
        "sliderUseAlbumArtColor",
        default: SliderColorEnum.white
    )
    static let playerColorTinting = Key<Bool>("playerColorTinting", default: true)
    
    // MARK: Gestures
    static let enableGestures = Key<Bool>("enableGestures", default: true)
    static let gestureSensitivity = Key<CGFloat>("gestureSensitivity", default: 200.0)
    // [eavesparrow] 手势控制完善：横向手势
    static let gestureTabSwitchEnabled = Key<Bool>("gestureTabSwitchEnabled", default: true)
    static let gestureMediaSwipeEnabled = Key<Bool>("gestureMediaSwipeEnabled", default: true)
    static let hoverSwitchTabs = Key<Bool>("hoverSwitchTabs", default: true)
    
    // MARK: Media playback
    static let coloredSpectrogram = Key<Bool>("coloredSpectrogram", default: true)
    static let enableSneakPeek = Key<Bool>("enableSneakPeek", default: false)
    static let sneakPeekStyles = Key<SneakPeekStyle>("sneakPeekStyles", default: .standard)
    static let waitInterval = Key<Double>("waitInterval", default: 3)
    static let showShuffleAndRepeat = Key<Bool>("showShuffleAndRepeat", default: false)
    static let enableLyrics = Key<Bool>("enableLyrics", default: true)
    /// 歌词字号（pt）
    static let lyricsFontSize = Key<Double>("lyricsFontSize", default:13)
    /// 歌词来源优先级：auto = 按匹配质量自动；netease / qq / kugou
    static let lyricsPreferredProvider = Key<String>("lyricsPreferredProvider", default: "auto")
    /// 启用/停用各歌词来源
    static let lyricsUseNetease = Key<Bool>("lyricsUseNetease", default: true)
    static let lyricsUseQQ = Key<Bool>("lyricsUseQQ", default: true)
    static let lyricsUseKugou = Key<Bool>("lyricsUseKugou", default: true)
    static let lyricsUseLRCLIB = Key<Bool>("lyricsUseLRCLIB", default: true)
    /// 本地 LRC 目录（security-scoped bookmark）+ 显示名
    static let lyricsLocalFolderBookmark = Key<Data>("lyricsLocalFolderBookmark", default: Data())
    static let lyricsLocalFolderName = Key<String>("lyricsLocalFolderName", default: "")
    // [eavesparrow] 歌词导出：自动保存到本地歌词文件夹
    static let lyricsAutoSaveToLocalFolder = Key<Bool>("lyricsAutoSaveToLocalFolder", default: false)
    static let lyricsAutoSaveBesideTrack = Key<Bool>("lyricsAutoSaveBesideTrack", default: false)
    static let lyricsAutoEmbedTag = Key<Bool>("lyricsAutoEmbedTag", default: false)

    // [eavesparrow] 剪贴板设置
    static let clipboardCaptureEnabled = Key<Bool>("clipboardCaptureEnabled", default: true)
    static let clipboardCaptureImages = Key<Bool>("clipboardCaptureImages", default: true)
    static let clipboardCaptureFiles = Key<Bool>("clipboardCaptureFiles", default: true)
    static let clipboardMaxItems = Key<Int>("clipboardMaxItems", default: 200)
    static let clipboardAutoPaste = Key<Bool>("clipboardAutoPaste", default: false)
    static let clipboardSearchMode = Key<String>("clipboardSearchMode", default: "exact")
    static let clipboardSortBy = Key<String>("clipboardSortBy", default: "lastCopiedAt")
    static let clipboardIgnoredApps = Key<[String]>("clipboardIgnoredApps", default: [])
    static let clipboardOnlyListedApps = Key<Bool>("clipboardOnlyListedApps", default: false)
    static let clipboardIgnoreRegexps = Key<[String]>("clipboardIgnoreRegexps", default: [])
    static let clipboardIgnoreUniversal = Key<Bool>("clipboardIgnoreUniversal", default: false)
    // [eavesparrow] 待办设置
    static let todoDefaultReminder = Key<String>("todoDefaultReminder", default: "none")
    static let todoShowCompleted = Key<Bool>("todoShowCompleted", default: true)
    // [eavesparrow] 记事设置
    static let notesSyncToNotesApp = Key<Bool>("notesSyncToNotesApp", default: true)
    static let notesFolderName = Key<String>("notesFolderName", default: "檐雀")

    // M3 特性插件：AI 智能记事 + 启动自动安装开关
    static let notesAIEnabled = Key<Bool>("notesAIEnabled", default: true)
    static let notesAIProvider = Key<String>("notesAIProvider", default: "ollama")
    static let notesAIBaseURL = Key<String>("notesAIBaseURL", default: "")
    static let notesAIModel = Key<String>("notesAIModel", default: "")
    static let featurePluginsAutoInstall = Key<Bool>("featurePluginsAutoInstall", default: true)
    /// 用户明确移除的功能插件（kind rawValue）：启动/周期自动安装跳过这些（手动点「安装」会移除该标记）
    static let featurePluginsDeclined = Key<[String]>("featurePluginsDeclined", default: [])
    /// F-08 首次引导横幅已展示的版本（一次性；版本跳变后再弹一次）
    static let featureBannerSeenVersion = Key<String>("featureBannerSeenVersion", default: "")
    /// 待办日历同步开关（P2：待办插件 → 专属「檐雀待办」日历）
    static let todoCalendarSyncEnabled = Key<Bool>("todoCalendarSyncEnabled", default: false)
    /// 桌面逐行歌词窗（复刻 LyricsX Karaoke 歌词窗）
    static let lyricsDesktopEnabled = Key<Bool>("lyricsDesktopEnabled", default: false)
    static let lyricsDesktopFontSize = Key<Double>("lyricsDesktopFontSize", default: 30)
    static let lyricsDesktopShowNext = Key<Bool>("lyricsDesktopShowNext", default: true)
    static let lyricsDesktopMouseHide = Key<Bool>("lyricsDesktopMouseHide", default: false)
    static let lyricsDesktopHideInScreenShot = Key<Bool>("lyricsDesktopHideInScreenShot", default: true)
    /// 窗口中心位置（相对屏幕 visibleFrame 的 0…1 比例）
    static let lyricsDesktopXFactor = Key<Double>("lyricsDesktopXFactor", default: 0.5)
    static let lyricsDesktopYFactor = Key<Double>("lyricsDesktopYFactor", default: 0.16)

    // [eavesparrow] 歌词三项增强：偏移 / 翻译 / 外观
    static let lyricsOffsetMs = Key<Int>("lyricsOffsetMs", default: 0)
    static let lyricsDesktopShowTranslation = Key<Bool>("lyricsDesktopShowTranslation", default: false)
    static let lyricsDesktopFontDesign = Key<String>("lyricsDesktopFontDesign", default: "default")
    static let lyricsDesktopColorHex = Key<String>("lyricsDesktopColorHex", default: "#FFFFFF")
    static let lyricsDesktopOutline = Key<Bool>("lyricsDesktopOutline", default: false)
    /// 桌面歌词文字发光（原版 LyricsX 的 glow 效果）
    static let lyricsDesktopGlow = Key<Bool>("lyricsDesktopGlow", default: false)
    static let lyricsDesktopOpacity = Key<Double>("lyricsDesktopOpacity", default: 1.0)
    static let lyricsDesktopBackground = Key<Bool>("lyricsDesktopBackground", default: false)

    // [eavesparrow] 歌词 P1 增补：菜单栏歌词 / 暂停隐藏 / 点击穿透 / 繁简 / 行过滤 / 错词
    static let lyricsMenuBarEnabled = Key<Bool>("lyricsMenuBarEnabled", default: false)
    static let lyricsMenuBarMergeWithIcon = Key<Bool>("lyricsMenuBarMergeWithIcon", default: false)
    static let lyricsDesktopHideOnPause = Key<Bool>("lyricsDesktopHideOnPause", default: false)
    static let lyricsDesktopClickThrough = Key<Bool>("lyricsDesktopClickThrough", default: false)
    static let lyricsChineseConvert = Key<String>("lyricsChineseConvert", default: "none")
    static let lyricsFilterEnabled = Key<Bool>("lyricsFilterEnabled", default: false)
    static let lyricsFilterRules = Key<String>("lyricsFilterRules", default: "")
    static let lyricsWrongLyricsKeys = Key<[String]>("lyricsWrongLyricsKeys", default: [])

    // [eavesparrow] 歌词 P2 增补：单行/竖排/注音/进度色/阴影色/精确搜索/优先双语/更多源/跟随播放器/Touch Bar
    static let lyricsDesktopSingleLine = Key<Bool>("lyricsDesktopSingleLine", default: false)
    static let lyricsDesktopVertical = Key<Bool>("lyricsDesktopVertical", default: false)
    static let lyricsDesktopFurigana = Key<Bool>("lyricsDesktopFurigana", default: false)
    static let lyricsDesktopProgressColorHex = Key<String>("lyricsDesktopProgressColorHex", default: "")
    static let lyricsDesktopShadowColorHex = Key<String>("lyricsDesktopShadowColorHex", default: "#000000")
    static let lyricsStrictSearch = Key<Bool>("lyricsStrictSearch", default: false)
    static let lyricsPreferBilingual = Key<Bool>("lyricsPreferBilingual", default: false)
    static let lyricsUseGecimi = Key<Bool>("lyricsUseGecimi", default: false)
    static let lyricsUseSyair = Key<Bool>("lyricsUseSyair", default: false)
    static let lyricsUseKuwo = Key<Bool>("lyricsUseKuwo", default: true)
    static let lyricsFollowPlayer = Key<Bool>("lyricsFollowPlayer", default: false)
    static let lyricsTouchBarEnabled = Key<Bool>("lyricsTouchBarEnabled", default: false)
    static let musicControlSlots = Key<[MusicControlButton]>(
        "musicControlSlots",
        default: MusicControlButton.defaultLayout
    )
    static let musicControlSlotLimit = Key<Int>(
        "musicControlSlotLimit",
        default: MusicControlButton.defaultLayout.count
    )
    
    // MARK: Battery
    static let showPowerStatusNotifications = Key<Bool>("showPowerStatusNotifications", default: true)
    static let showBatteryIndicator = Key<Bool>("showBatteryIndicator", default: true)
    static let showBatteryPercentage = Key<Bool>("showBatteryPercentage", default: true)
    static let showPowerStatusIcons = Key<Bool>("showPowerStatusIcons", default: true)
    
    // MARK: Downloads
    static let enableDownloadListener = Key<Bool>("enableDownloadListener", default: true)
    static let enableSafariDownloads = Key<Bool>("enableSafariDownloads", default: true)
    static let selectedDownloadIndicatorStyle = Key<DownloadIndicatorStyle>("selectedDownloadIndicatorStyle", default: DownloadIndicatorStyle.progress)
    static let selectedDownloadIconStyle = Key<DownloadIconStyle>("selectedDownloadIconStyle", default: DownloadIconStyle.onlyAppIcon)
    
    // MARK: HUD
    static let hudReplacement = Key<Bool>("hudReplacement", default: false)
    static let inlineHUD = Key<Bool>("inlineHUD", default: false)
    static let enableGradient = Key<Bool>("enableGradient", default: false)
    static let systemEventIndicatorShadow = Key<Bool>("systemEventIndicatorShadow", default: false)
    static let systemEventIndicatorUseAccent = Key<Bool>("systemEventIndicatorUseAccent", default: false)
    static let showOpenNotchHUD = Key<Bool>("showOpenNotchHUD", default: true)
    static let showOpenNotchHUDPercentage = Key<Bool>("showOpenNotchHUDPercentage", default: true)
    static let showClosedNotchHUDPercentage = Key<Bool>("showClosedNotchHUDPercentage", default: false)
    // Option key modifier behaviour for media keys
    static let optionKeyAction = Key<OptionKeyAction>("optionKeyAction", default: OptionKeyAction.openSettings)
    
    // MARK: Shelf
    static let eavesparrowShelf = Key<Bool>("eavesparrowShelf", default: true)
    static let openShelfByDefault = Key<Bool>("openShelfByDefault", default: true)
    static let shelfTapToOpen = Key<Bool>("shelfTapToOpen", default: true)
    static let quickShareProvider = Key<String>("quickShareProvider", default: QuickShareProvider.defaultProvider.id)
    static let copyOnDrag = Key<Bool>("copyOnDrag", default: false)
    static let autoRemoveShelfItems = Key<Bool>("autoRemoveShelfItems", default: false)
    static let expandedDragDetection = Key<Bool>("expandedDragDetection", default: true)
    
    // MARK: Calendar
    static let calendarSelectionState = Key<CalendarSelectionState>("calendarSelectionState", default: .all)
    static let hideAllDayEvents = Key<Bool>("hideAllDayEvents", default: false)
    static let showFullEventTitles = Key<Bool>("showFullEventTitles", default: false)
    static let autoScrollToNextEvent = Key<Bool>("autoScrollToNextEvent", default: true)
    
    // MARK: Fullscreen Media Detection
    static let hideNotchOption = Key<HideNotchOption>("hideNotchOption", default: .nowPlayingOnly)
    
    // MARK: Media Controller
    static let mediaController = Key<MediaControllerType>("mediaController", default: defaultMediaController)
    
    // MARK: Advanced Settings
    static let useCustomAccentColor = Key<Bool>("useCustomAccentColor", default: false)
    static let customAccentColorData = Key<Data?>("customAccentColorData", default: nil)
    // Show or hide the title bar
    static let hideTitleBar = Key<Bool>("hideTitleBar", default: true)
    
    // Helper to determine the default media controller based on NowPlaying deprecation status
    static var defaultMediaController: MediaControllerType {
        if MusicManager.shared.isNowPlayingDeprecated {
            return .appleMusic
        } else {
            return .nowPlaying
        }
    }

    static let didClearLegacyURLCacheV1 = Key<Bool>("didClearLegacyURLCache_v1", default: false)
}
