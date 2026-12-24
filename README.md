# 檐雀 Eaves Sparrow (EavesSparrow)

檐雀是运行在 MacBook 刘海（notch）上的动态控制中心：音乐控制台 + 桌面同步歌词 + 日历 + 文件搁架 + 剪贴板历史 + 待办 + 快速记事 + 投屏接收 + 跨端互传，全部收进屏幕顶部那块「檐下」——像麻雀栖在檐上唱歌。

> 英文名 **Eaves Sparrow**（eave 屋檐 + sparrow 麻雀）；技术名 / 仓库 / Bundle ID 沿用 `EavesSparrow` / `com.zliz.eavesparrow`。显示名随系统语言本地化：中文系统显示「檐雀」，英文系统显示 "Eaves Sparrow"；也可在 设置 → 通用 → 语言 手动选择。

> 檐雀是基于 [Boring Notch](https://github.com/TheBoredTeam/boring.notch)（GPL-3.0，TheBoredTeam）修改的衍生作品，并融合 LyricsX 生态（[LyricsKit](https://github.com/ddddxxx/LyricsKit)，MPL-2.0）的歌词能力，以及「幕投 / Macast Next」的投屏服务层。按 GPLv3 要求在此声明：本项目为 Boring Notch 的衍生作品，保留其原有版权与许可；改动记录见 `CHANGELOG.md`。

## 功能

- 🎵 **全系统音乐控制**：MediaRemote 读取任意 App 的 Now Playing，控制播放/切歌/进度/音量；Apple Music、Spotify、YouTube Music 深度支持；播放按钮、进度条、收藏/循环等槽位可自定义
- 🎤 **桌面逐行歌词**：LyricsKit 多源搜索（网易云 / QQ 音乐 / 酷狗 + lrclib 兜底）+ 本地 LRC 文件夹 + 手动搜索选用；卡拉OK 逐字填充的桌面歌词窗（字号 / 下一行 / 译文双语行 / 偏移校正 / 字体 / 颜色 / 描边 / 不透明度 / 背景胶囊，全屏 App 上也可见）
- 💾 **歌词导出**：保存为 `.lrc`、自动保存到本地歌词文件夹、把歌词写入当前曲目音频标签（MP3 ID3v2 / M4A ©lyr / FLAC VORBIS_COMMENT）
- 📊 实时音频律动条（本地 SwiftUI 绘制）、专辑封面取色
- 📅 日历 / 提醒事项集成（EventKit），主页日程 + 待办
- 📦 **文件架**：拖放 + AirDrop / QuickLook + 网页快传扫码 + 互传（LocalSend）+ 消息收发
- 📋 **剪贴板历史（Maccy 风格）**：文本（保 HTML/RTF 富文本）/ 图片（Vision OCR 可搜）/ 文件捕获；来源 App 图标、复制次数；精确/模糊/正则/混合搜索 + 命中高亮；全键盘操作（↑↓ · ↩ · ⌥↩ 自动粘贴 · ⌥⇧↩ 无格式粘贴 · ⌥⌫ · ⌥P 置顶 · ⌥1‑9 置顶直选）；忽略 App/白名单/正则/通用剪贴板；查看详情预览；历史上限可调
- ☑️ **待办 & 记事**：待办写进系统提醒事项（EventKit，小浮窗带提醒时间选项）；记事本地保存并同步到系统备忘录；快捷键 ⌘⇧T / ⌘⇧N（可自定义）
- 🔢 **验证码提取（可选开关，默认关）**：监听「信息」/「邮件」/ 系统通知里的验证码 → 光标旁悬浮窗（复制 / 粘贴 / 回车 / 点击验证码直输）或自动粘贴；关键词 + 正则可调；设置 → 工具 → 验证码（需完全磁盘访问 + 辅助功能）
- 📡 **投屏接收**：DLNA / UPnP、Google Cast、NVA（B 站弹幕）、果多 TV（GuoDuo 协议：果多手机版发现、投到电视、手机遥控）、照片轮播、音频投屏、电视直播、网页管理；投屏状态在刘海主页与投屏面板查看。内嵌播放器（libmpv）、Google Cast 接收器、果多取流核心（lvguo-core）与**电视直播（live）** 为**按需下载插件**（设置 → 投屏 点「下载并启用」即可，自动校验安装）
- 📺 **电视直播（live 插件）**：自动发现公开 IPTV 直播源（内置 iptv-org 中国/香港/台湾、YanG-1989、vbskycn、Kimentanm），合并去重、并发验证（m3u8 + 分片 + ffprobe 清晰度）后按「央视 / 卫视 / 地方 / 港澳台」分类；装好后在**刘海灵动岛**「电视直播」下拉里按分组选台播放，或打开「直播管理」窗口订阅/编辑源文件（`~/Library/Application Support/EavesSparrow/Live/sources.json`）、查看筛测结果；每 24 小时可自动更新
- 🖥️ **系统 HUD 替换**（音量 / 亮度 / 媒体键）· 🔋 电量活动
- ✋ **手势控制（Beta）**：展开时左右滑动切换标签页，收起时左右滑动切歌，上下滑动开/关刘海
- 🔐 **权限中心**：7 项系统权限状态一页看全，一键开启/深链系统设置
- 📐 **刘海自适应**：按 `safeAreaInsets` + 机型自动匹配每台 Apple 机器的真实刘海尺寸；无刘海屏幕（iMac/外接屏）自动降级为悬浮胶囊
- 🔄 **自动更新**：Sparkle 2（EdDSA 签名 appcast）

## 系统要求

- macOS **14 Sonoma** 或更新
- 带刘海的 MacBook（13/14/15/16"）体验最佳；无刘海屏幕自动为胶囊模式

## 安装

1. 到 [Releases](https://github.com/zlizpro/eaves-sparrow/releases) 下载 `EavesSparrow-<版本>.zip`，解压后把 `EavesSparrow.app` 拖进「应用程序」
2. 当前发布使用项目自签证书签名（`Eaves Sparrow Signing`，未做 Apple 公证），首次打开需：右键 `EavesSparrow.app` → 打开；或终端执行
   ```shell
   xattr -dr com.apple.quarantine /Applications/EavesSparrow.app
   ```
3. 首次使用会按需请求权限：日历 / 提醒事项 / 通知 / 本地网络（投屏、互传）/ 自动化（音乐、备忘录）/ 辅助功能（HUD 替换）。可在 设置 → 权限 查看并一键引导开启

## 构建（开发）

```shell
git clone https://github.com/zlizpro/eaves-sparrow.git
cd eaves-sparrow
open EavesSparrow.xcodeproj        # Xcode 中 ⌘R 运行（scheme: eavesparrow / EavesSparrowXPCHelper）
```

命令行：

```shell
xcodebuild -project EavesSparrow.xcodeproj -scheme eavesparrow -configuration Debug build
```

发布（一键，自签证书 `Eaves Sparrow Signing` 签名）：

先改 `EavesSparrow.xcodeproj` 里的 `MARKETING_VERSION`（= 版本号）与 `CURRENT_PROJECT_VERSION`（= 递增的 build 号），然后：

```shell
Scripts/release.sh <版本> <build> --notes "本次更新摘要"     # 或 --notes-file RELEASE_NOTES_v<版本>.md
```

脚本做的事：Release 构建 → 校验版本 → 打 `EavesSparrow-<版本>.zip`（`~/dev/eavesparrow-release/`）→
提交/推送 main + tag → 等 GitHub Pages 部署并校验 feed → `gh release create` 上传 zip 并校验资产。

插件（可选二进制，独立于 App 发版）：`Scripts/build_plugin.sh [all|libmpv|cast-receiver|lvguo-core|live] <版本>` 生成插件 zip 并更新 `updater/plugins.json`；插件 Release tag 为 `plugin-libmpv-<版本>` / `plugin-cast-receiver-<版本>` / `plugin-lvguo-core-<版本>` / `plugin-live-<版本>`。`live` 插件源码在 `LivePlugin/main.swift`（`eaves-live` CLI：update / list / verify / sources）。

> 部署：GitHub Pages，`.github/workflows/static.yml` 在 main 推送时把 `updater/` 发布到 Pages（appcast.xml + plugins.json）。
> EdDSA 公钥在 `eavesparrow/Info.plist` 的 `SUPublicEDKey`；签名私钥在登录钥匙串 + `~/.config/eavesparrow/sparkle_private_key`。

## 许可与分发

- 整体：**GPL-3.0**（继承自 Boring Notch）；LyricsKit 相关：**MPL-2.0**（文件级，保留原许可头）
- 三方依赖清单：[`THIRD-PARTY.md`](THIRD-PARTY.md)（上游另有 `THIRD_PARTY_LICENSES`）
- 使用 MediaRemote / SkyLight 等私有框架：**可经 Developer ID + 公证分发，不可上架 Mac App Store**

## 致谢

- [TheBoredTeam/boring.notch](https://github.com/TheBoredTeam/boring.notch) — 基底（GPL-3.0）
- [dddddxxx/LyricsX 生态](https://github.com/ddddxxx) — 歌词数据层 LyricsKit（MPL-2.0）
- 投屏服务层来自同作者的 [MacastNext / 幕投](https://github.com/zlizpro/MacastNext)
- [Lakr233/NotchDrop](https://github.com/Lakr233/NotchDrop)、[ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) — 上游致谢
- 图标与网站原始致谢：@maxtron95、@himanshhhhuv（见 Boring Notch 原 README）
