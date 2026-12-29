# THIRD-PARTY 许可清单（檐雀 / EavesSparrow）

## 基底与融合

| 项目 | 许可 | 说明 |
|---|---|---|
| [TheBoredTeam/boring.notch](https://github.com/TheBoredTeam/boring.notch) | GPL-3.0 | 本项目基底；保留其 LICENSE 与版权头 |
| [dddddxxx/LyricsKit](https://github.com/ddddxxx/LyricsKit) | MPL-2.0 | 歌词搜索/解析/缓存数据层（P1 引入）；MPL 文件保留原许可头 |
| [dddddxxx/ColorArtwork](https://github.com/ddddxxx/ColorArtwork) | MIT | 封面取色（可选二期） |

## SPM 依赖（Xcode Package.resolved）

| 包 | 版本 | 许可 |
|---|---|---|
| ChimeHQ/AsyncXPCConnection | 1.3.0 | MIT |
| sindresorhus/Defaults | 9.0.6 | MIT |
| sindresorhus/KeyboardShortcuts | 2.4.0 | MIT |
| sindresorhus/LaunchAtLogin-Modern | 1.1.0 | MIT |
| TheBoredTeam/MacroVisionKit | 0.2.0 | （上游许可） |
| EmergeTools/Pow | 1.0.5 | MIT |
| Lakr233/SkyLightWindow | 1.0.0 | （上游许可；SkyLight 私有框架封装） |
| sparkle-project/Sparkle | 2.9.1 | BSD-3 |
| apple/swift-collections | 1.3.0 | Apache-2.0 |
| swiftlang/swift-syntax | 602.0.0 | Apache-2.0 |
| siteline/swiftui-introspect | 1.3.0 | MIT |
| zlizpro/MacastNext（幕投，融合的投屏服务层 `eavesparrow/Cast/` 与 cast-receiver 资源） | 0.8.1 | GPL-3.0（与檐雀同协议） |
| libmpv / FFmpeg（Homebrew mpv 0.42.0 的 libmpv.2.dylib 及依赖；v0.2.8 起作为可选插件随 Release 提供，不再内置主程序） | 0.42.0 | LGPL-2.1+ / GPL（构建） |
| [Amor5207/lvguo-core](https://github.com/Amor5207/lvguo-core)（果多 TV 协议的取流核心；可选插件，首次启用「果多 TV」协议时从 GitHub Release 下载 lvguo-core-macos-*.dylib，sha256 校验） | 1.5.1 | GPL-3.0（与檐雀同协议） |

> 各包精确许可以其仓库 LICENSE 为准；引入新版本时同步更新本表。

- App icon sparrow silhouette: Passer domesticus by Andy Wilson via PhyloPic, CC0 1.0 (public domain)

- [jseparator/CastPlus](https://github.com/jseparator/CastPlus)（华为 Cast+ 接收内核，基于 Uotan-Dev/CastPlus；MIT License，版权归 Uotan-Dev / jseparator）：Cast+ 鸿蒙投屏插件的 Rust 接收二进制与原生播放器 Swift 文件（NativeChannel/NativeMedia/NativeWindow）取自 v0.1.24 (a3b3e36)；插件按需下载，保留 MIT 声明。
