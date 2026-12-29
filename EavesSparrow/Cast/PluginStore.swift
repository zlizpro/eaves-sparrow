//
//  PluginStore.swift
//  eavesparrow
//
//  可选二进制插件（libmpv / cast-receiver / lvguo-core / live）的目录、下载、校验、
//  安装逻辑已抽到共享包 MacPluginKit（与幕投 MacastNext 共用同一份实现与插件目录清单）。
//  这里只做类型桥接 + 檐雀宿主配置（目录、文案、日志、安装后联动）。
//

import Foundation
@_exported import MacPluginKit

typealias PluginKind = MacPluginKit.PluginKind
typealias PluginManifest = MacPluginKit.PluginManifest
typealias PluginCatalogEntry = MacPluginKit.PluginCatalogEntry
typealias PluginInstallState = MacPluginKit.PluginInstallState
typealias PluginInstallError = MacPluginKit.PluginInstallError
typealias PluginStore = MacPluginKit.PluginStore
typealias PluginInstaller = MacPluginKit.PluginInstaller

extension PluginKind {
    var title: String { L.t(zhTitle, enTitle) }
}

/// 檐雀的插件配置。
func configureMacPluginKit() {
    PluginKit.shared.configure(PluginKitConfig(
        appSupportDirName: "EavesSparrow",
        catalogEnvVar: "EAVES_PLUGIN_CATALOG_URL",
        defaultCatalogURLString: "https://zlizpro.github.io/eaves-sparrow/plugins.json",
        localize: { zh, en in L.t(zh, en) },
        logInfo: { line in Log.shared.info(line) },
        logError: { line in Log.shared.error(line) },
        afterInstall: { kind in
            switch kind {
            case .lvguoCore:
                if AppModel.shared.settings.guoduoEnabled {
                    AppModel.shared.castPluginDidChange()
                } else {
                    AppModel.shared.setGuoduo(true)
                }
            case .libmpv:
                // 预热：首次 dlopen 50+ 个 dylib 可能要十几秒（系统校验），放后台先加载掉
                DispatchQueue.global(qos: .utility).async { _ = MPVLoader.shared.load() }
            case .castplus:
                if AppModel.shared.settings.castPlusEnabled {
                    AppModel.shared.castPlusPluginDidChange()
                } else {
                    AppModel.shared.setCastPlus(true)
                }
            case .featureNotes, .featureTodo, .featureClipboard:
                // 特性插件装好：重建 host 实例 + 刷新门面数据（剪贴板另起监控）
                FeatureRuntime.shared.invalidate(kind)
                Task { @MainActor in
                    if kind == .featureClipboard { ClipboardMonitor.shared.start() }
                    QuickNoteStore.shared.reload()
                    await TodoManager.shared.reload()
                    ClipboardMonitor.shared.reload()
                }
            case .featureMessauto:
                FeatureRuntime.shared.invalidate(kind)
                Task { @MainActor in MessAutoManager.shared.applySettings() }
            default:
                break
            }
        },
        afterUpdate: { kind in
            switch kind {
            case .lvguoCore:
                // 更新已安装的核心：仅在功能开着时重启投屏服务，不自动改开关
                if AppModel.shared.settings.guoduoEnabled || AppModel.shared.settings.castReceiveEnabled {
                    AppModel.shared.castPluginDidChange()
                }
            case .libmpv:
                DispatchQueue.global(qos: .utility).async { _ = MPVLoader.shared.load() }
            case .castplus:
                if AppModel.shared.settings.castPlusEnabled { AppModel.shared.castPlusPluginDidChange() }
            case .featureNotes, .featureTodo, .featureClipboard:
                FeatureRuntime.shared.invalidate(kind)
                Task { @MainActor in
                    QuickNoteStore.shared.reload()
                    await TodoManager.shared.reload()
                    ClipboardMonitor.shared.reload()
                }
            case .featureMessauto:
                FeatureRuntime.shared.invalidate(kind)
                Task { @MainActor in MessAutoManager.shared.applySettings() }
            default:
                break
            }
        },
        afterUninstall: { kind in
            switch kind {
            case .libmpv:
                // 正在用内嵌播放器 → 自动切到可用的外部播放器
                if AppModel.shared.playerKind == .embedded {
                    if MPVProcessEngine.resolveMPVPath() != nil {
                        AppModel.shared.setPlayer(.mpv)
                    } else if MPVProcessEngine.resolveIINAPath() != nil {
                        AppModel.shared.setPlayer(.iina)
                    } else {
                        AppModel.shared.setPlayer(.browser)
                    }
                }
            case .castReceiver:
                if AppModel.shared.settings.castEnabled { AppModel.shared.setCast(false) }
            case .castplus:
                if AppModel.shared.settings.castPlusEnabled { AppModel.shared.setCastPlus(false) }
            case .lvguoCore:
                if AppModel.shared.settings.castReceiveEnabled {
                    AppModel.shared.castPluginDidChange()
                } else if AppModel.shared.settings.guoduoEnabled {
                    AppModel.shared.setGuoduo(false)
                }
            case .live:
                LiveService.shared.pluginUninstalled()
                if AppModel.shared.settings.liveEnabled { AppModel.shared.setLive(false) }
            case .featureNotes, .featureTodo, .featureClipboard:
                FeatureRuntime.shared.invalidate(kind)
                if kind == .featureClipboard { ClipboardMonitor.shared.stop() }
                Task { @MainActor in
                    QuickNoteStore.shared.reload()
                    await TodoManager.shared.reload()
                    ClipboardMonitor.shared.reload()
                }
            case .featureMessauto:
                FeatureRuntime.shared.invalidate(kind)
                Task { @MainActor in MessAutoManager.shared.applySettings() }
            default:
                break
            }
        }
    ))
}
