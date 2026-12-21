# 檐雀 Eaves Sparrow (Yanque)

檐雀是运行在 MacBook 刘海（notch）上的动态控制中心：音乐控制台 + 同步歌词 + 实时视觉化 + 日历 + 文件搁架（AirDrop）+ 系统 HUD 替换，全部收进屏幕顶部那块"檐下"——像麻雀栖在檐上唱歌。

> 英文名 **Eaves Sparrow**（eave 屋檐 + sparrow 麻雀）；技术名 / 仓库 / Bundle ID 沿用 `Yanque` / `com.zliz.yanque`。显示名随系统语言本地化：中文系统显示「檐雀」，英文系统显示 "Eaves Sparrow"；也可在 设置 → 通用 → 语言 手动选择（支持 16 种语言 / 跟随系统）。

> 檐雀是基于 [Boring Notch](https://github.com/TheBoredTeam/boring.notch)（GPL-3.0，TheBoredTeam）修改的衍生作品，并融合 LyricsX 生态（[LyricsKit](https://github.com/ddddxxx/LyricsKit)，MPL-2.0）的歌词能力。按 GPLv3 要求在此声明：本项目为 Boring Notch 的衍生作品，保留其原有版权与许可；本项目的改动记录见 `CHANGELOG.md`。

## 功能

- 🎵 **全系统音乐控制**：MediaRemote 读取任意 App 的 Now Playing，控制播放/切歌/进度/音量；Apple Music、Spotify、YouTube Music 深度支持
- 🎤 **同步歌词**：行级同步歌词显示于刘海（数据层来自 LyricsKit：多 provider 搜索 + LRC 解析 + 缓存）
- 📊 实时音频视觉化（Metal shader）
- 📅 日历/提醒事项集成（EventKit）
- 📦 文件搁架：拖放 + AirDrop/QuickShare + Quick Look
- 🖥️ 系统 HUD 替换（音量/亮度/媒体键）
- 📷 刘海摄像头镜像、🔋 电量活动、⬇️ 下载指示
- 📐 **刘海自适应**：按 `safeAreaInsets` + 机型自动匹配每台 Apple 机器的真实刘海尺寸；无刘海屏幕（iMac/外接屏）自动降级为悬浮胶囊

## 系统要求

- macOS **14 Sonoma** 或更新
- 带刘海的 MacBook（13/14/15/16"）体验最佳；无刘海屏幕自动为胶囊模式

## 构建（开发）

```shell
git clone https://github.com/zlizpro/yanque.git
cd yanque
open Yanque.xcodeproj        # Xcode 中 ⌘R 运行（scheme: yanque / YanqueXPCHelper）
```

命令行：

```shell
xcodebuild -project Yanque.xcodeproj -scheme yanque -configuration Debug build
```

## 许可与分发

- 整体：**GPL-3.0**（继承自 Boring Notch）；LyricsKit 相关：**MPL-2.0**（文件级，保留原许可头）
- 三方依赖清单：[`THIRD-PARTY.md`](THIRD-PARTY.md)（上游另有 `THIRD_PARTY_LICENSES`）
- 使用 MediaRemote / SkyLight 等私有框架：**可经 Developer ID + 公证 DMG 分发，不可上架 Mac App Store**

## 致谢

- [TheBoredTeam/boring.notch](https://github.com/TheBoredTeam/boring.notch) — 基底（GPL-3.0）
- [dddddxxx/LyricsX 生态](https://github.com/ddddxxx) — 歌词数据层 LyricsKit（MPL-2.0）
- [Lakr233/NotchDrop](https://github.com/Lakr233/NotchDrop)、[ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) — 上游致谢
- 图标与网站原始致谢：@maxtron95、@himanshhhhuv（见 Boring Notch 原 README）
