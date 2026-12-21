# CHANGELOG — 檐雀（Yanque）

> GPLv3 衍生作品改动记录（相对 Boring Notch 基底）。

## 2026-12-21 基线 + 檐雀化

### 品牌（Boring Notch → 檐雀/Yanque）
- 产品名 / 显示名 / Bundle ID 全面替换：`Yanque.app`，显示名「檐雀」，Bundle ID `com.zliz.yanque`（XPC helper：`com.zliz.yanque.YanqueXPCHelper`，服务名同步）
- 目标 / 模块 / 目录 / 类名：`boringNotch`→`yanque`，`BoringNotchXPCHelper`→`YanqueXPCHelper`，`Boring*` 类 → `Yanque*`
- 工程改名 `Yanque.xcodeproj`（scheme：yanque / YanqueXPCHelper）
- UI 文案：欢迎页 / 权限引导 / 设置窗标题 / 菜单 → 檐雀；releaseName 代号 "檐雀 🐦"
- Sparkle 更新源切走：SUFeedURL → `https://zlizpro.github.io/yanque/appcast.xml`（appcast 置空，自有更新历史从 0 开始；SUPublicEDKey 待 P3 发布时换自有 EdDSA 密钥对）
- 文档重写：README / CONTRIBUTING / SECURITY；新增 THIRD-PARTY.md（GPL-3.0 + MPL-2.0 组合说明）
- 保留项（合规要求，非品牌）：GPL-3.0 LICENSE、原版权头、THIRD_PARTY_LICENSES、SPM 依赖上游仓库地址

### 图标（2026-12-21）
- 新图标「极光雀」：深空底 + 青紫渐变光环 + 白麻雀 + 环外声波弧 + 极光丝带/星点（squircle 容器，1024 母版）
- `Assets.xcassets/AppIcon.appiconset` 全套 10 档（16/32/128/256/512 + @2x，mac idiom）替换原 Boring Notch 图标

### 英文名与本地化（2026-12-21）
- 英文名 **Eaves Sparrow**（檐雀直译）：`en.lproj/InfoPlist.strings` + `zh-Hans.lproj/InfoPlist.strings` 本地化 `CFBundleDisplayName` / `CFBundleName`（英文系统 → Eaves Sparrow，中文系统 → 檐雀，其余语言回退英文）
- 语言选择：设置 → 通用 → 语言，可选「跟随系统」或 16 种语言（English / English (UK) / 简体中文 / Deutsch / Español / Français / Italiano / 한국어 / Polski / Português (Brasil) / Русский / Türkçe / Українська / العربية / Čeština / Magyar）；选择后重启应用生效（弹窗「立即重启 / 稍后」）
- 实现：`helpers/LanguageManager.swift` + Defaults key `appLanguage`（默认 `system`）；`App.init` / `applicationWillFinishLaunching` 写入或清除 `AppleLanguages`；`Localizable.xcstrings` 补 7 条新文案（en + zh-Hans）
- 中文翻译补齐：上游 78 条 zh-Hans 值=英文的条目补译 + 8 条 catalog 缺失 key（剪贴板/待办/笔记/传输/登录时启动/启用镜像/播放器着色/檐雀团队署名）+ 术语统一（Notch→刘海、Sneak Peek→速览）+ `Launch at login` 改用 LocalizedStringKey（LaunchAtLogin 包 `some StringProtocol` 重载不本地化）

### 歌词（规划中）
- 现状：Boring Notch 自带单行 Marquee 同步歌词（`enableLyrics`，Beta）
- 计划 P1/P2：引入 LyricsKit（MPL-2.0）多 provider 数据层 + 自研 SwiftUI 滚动歌词视图（逐行高亮 + 自动跟随 + 拼音可选）
