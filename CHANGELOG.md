## 0.3.45 (build 81) — 2026-12-31

- 新增投屏配对/设备信任层：Cast+ 配对成功或网页 `/pair` 输入 6 位配对码后记录设备 IP；DLNA / NVA 投屏按名单放行，未配对返回 403 并提示配对地址
- 设置页新增「投屏配对」卡片：配对开关、生成 6 位配对码（5 分钟有效）、查看/移除已配对设备；默认要求配对
- GET/POST `/pair` 手机浏览器配对页；Cast+ 配对事件自动写入信任列表

# CHANGELOG — 檐雀（EavesSparrow）

- **0.3.49 / build 85**：网页上传页统一深色卡片风格：新增「发消息到电脑」输入框与发送按钮（消息显示在「檐雀 · 消息」窗口），和上传文件、Mac 文件列表/下载一起呈现，与幕投网页页一致

- **0.3.48 / build 84**：① 修复网页上传二维码/固定上传地址误用 Google Cast 端口（8009）导致手机扫码 324 ERR_EMPTY_RESPONSE → 改用 DLNA HTTP 端口并优先选择真实局域网 IP；② 收件箱统一到 `~/Downloads/檐雀/`（LocalSend 接收 / 网页上传 / 扫码网页传共用，不再按日期分子目录）；③ 网卡选择加固：LocalSend 组播 / SSDP 自动跳过虚拟网卡与 198.18 fake-ip；④ 投屏设置 HTTP 端口显示修正为 DLNA HTTP 端口

- **0.3.44 / build 80**：消息窗口底部新增「网页上传」入口：打开二维码/链接面板（`http://<局域网IP>:<投屏端口>/files`），支持复制链接、在浏览器打开；投屏接收未开启时可在面板内一键启动

- **0.3.43 / build 79**：菜单栏下拉菜单新增「发送消息…」入口，点击直接打开消息窗口（选择设备 / 发送文字 / 发送文件），无需先打开灵动岛

- **0.3.42 / build 78**：① 消息窗口重做为现代卡片风格（渐变头部/空状态/气泡/胶囊设备选择/新版输入栏），消息改为按时间从上到下并自动滚到底部；② 统一独立窗口风格：果多账号登录、电视直播管理/订阅管理、搜索歌词窗口改为同套卡片风格，Cast+ 播放窗口标题改为「檐雀 · Cast+ 投屏」；③ 新增共享主题 `EavesTheme`，全部配色动态适配系统浅色/深色；④ 设置 → 外观 新增「主题」选择（跟随系统 / 浅色 / 深色，立即生效并持久化）；⑤ 设置中心与全部独立窗口默认跟随系统外观，不再强制深色

- **0.3.41 / build 77**：① 新增 Cast+（华为鸿蒙无线投屏）插件 `castplus`（jseparator/CastPlus v0.1.24 Rust 内核，MIT，~2.2 MB 双架构）：鸿蒙手机「控制中心 → 无线投屏」可发现本机，6 位 PIN 配对 + 钥匙串 HiChain 免输码重连；宿主内置 CastPlus 原生播放器（VideoToolbox 硬解 + Metal + AVFoundation、交互/观影双模式、自动裁剪、W/F/C/M/Esc 快捷键）与 UIBC 反控（点击/长按/拖动/滚轮/方向键/右键或 Esc 返回，C 开关）；画质 6 档 / 画面比例 4 种；单实例端口检测（UDP 5684 / TCP 62110）与残留 helper 清理；② 设置→投屏 重做为「基础 / 投屏协议 / 播放 / 高级」分类折叠卡片（手风琴，标题带状态摘要）；③ 设置→插件 的「引擎插件」纳入 Cast+ 并统一提供安装/更新/移除；未安装的引擎插件在投屏页隐藏对应设置项与名称；④ Cast+ 服务审计修复（管道 EOF 线程泄漏、停止时主线程等待、错误状态覆盖等）；⑤ 同步上游更新脚本 `Scripts/update_castplus_upstream.sh` + 每周检查提醒


- **0.3.40 / build 76**：移除投屏「网页设置」（与设置页重复且端口指错）：删设置→投屏的「打开网页设置」按钮、`GET /` 与 `/api?query=…` 路由、WebAdmin 页面 HTML/`api`/未用 `filesPage`（保留 `/files` 手机网页上传页与 DLNA/上传相关路由）；footer 文案同步更新

- **0.3.39 / build 75**：① 待办日历同步入口 —— 设置→待办「日历同步」开关，待办增删改/勾选/启动时同步到专属「檐雀待办」日历（60 天滚动、完成 90 天 ✓、撞车记日志）；② 插件管理改进 —— per-plugin 移除记忆（移除的插件不再在启动/周期自动装回，插件页该行显示「已移除 · 不会自动装回」+ 安装；其它未装插件照常自动装）+ 周期检查（每 6 小时静默升级/补装，env `EAVESSPARROW_PLUGIN_CHECK_INTERVAL` 可覆盖）；③ 记事 AI 设置对齐 Pinemark —— 地址/模型输入框显示生效默认值（不再空白）、新增 OpenAI 引擎、通义千问（Qwen）、换引擎回落默认值、footer 显示当前默认模型；本地 Ollama 模型下拉（/api/tags 自动拉取 + 刷新）；④ AI 整理并入快速记事浮窗（同一窗口：AI 整理按钮 → 结果区 → 生成待办 / 存为记事 / 重新整理，窗口自动增高）；⑤ AI 提取质量 —— prompt 强制同语言标题 + 示例、相对日期（今天/明天/后天…）按本地日历定、Ollama temperature 0；待办「明天」行显示时间（明天 06:00）；⑥ 体检修复 —— 插件调用按 kind 串行锁、设置页「测试」改后台不卡主线程、`as!` 改可选绑定、MessAuto poll/诊断改后台、剪贴板轮询后台+去重、歌词行缓存、Timer 去 Task 包装、互传快照替代 main.sync、通知 token 清理、删 5 个死代码类型；⑦ 特性插件 1.0.1（notes / todo / clipboard / messauto）

- **0.3.38 / build 74**：① 插件发现性补全 —— 侧栏「插件」徽标（「N 个可装」/「有更新」）、首次引导横幅（版本跳变后一次性，点一下进插件页）、空状态提示 chip（设置→快捷方式 Quick capture 区，某功能未装时显示「…功能未安装 · 去设置 → 插件安装」，点击直达插件页，装了即消失）；② 验证码（MessAuto）改为特性插件 **feature-messauto**（P2 第一刀）—— 监控/解析逻辑（信息 chat.db / 邮件 / 通知中心 三监听源 + 验证码提取 + 5s 去重）进插件，悬浮窗 / 自动粘贴 / 逐字直输 / 设置页留檐雀；设置侧栏「验证码」项按插件安装显隐，插件页可安装/更新/移除，启动 5 秒自动装；③ 启动自动安装功能插件改为仅在 catalog 有条目时执行

- **0.3.37 / build 73**：特性插件化 P1 —— 记事 / 待办 / 剪贴板三个功能改为运行时特性插件（feature-notes / feature-todo / feature-clipboard，dylib + JSON ABI，逻辑在插件、界面仍在檐雀，数据位置不变零迁移）；设置新增「插件」页（功能插件 安装/更新/移除 + 启动自动安装开关、引擎插件只读）；刘海页签与设置侧栏按安装状态显隐，启动 5 秒后静默自动安装缺失的功能插件；记事页新增「AI 智能记事」气泡（贴文字 → Ollama 本地/云端三键结果 title/dueDate/eventTime → 一键生成待办或存为记事），设置→笔记新增 AI 设置块（引擎下拉、地址、模型、API Key 存钥匙串、测试按钮）；待办插件内置「檐雀待办」日历同步

- **0.3.36 / build 72**：插件逻辑抽到共享包 MacPluginKit（与幕投共用一套下载/校验/安装/更新与 lvguo-core dlopen 封装，lvguo-core ABI 版本加载时强制校验=1）；启动 5 秒后静默自动检查并升级已安装插件（只覆盖更新已有插件，不自动打开功能开关，失败保留旧版）——上游更新 lvguo-core 后无需更新主程序即可自动换新 dylib

- **0.3.35 / build 71**：切下一集不再闪窗 —— mpv 加 `--keep-open=yes` 留最后一帧保持窗口/尺寸，EOF 改由 `eof-reached` 触发（不再经过 idle 销毁窗口）；同一窗口连续播下一集（实测窗口 ID 11914 与 480×854 尺寸全程不变）；最后一集/无续集仍 4 秒回收窗口；加载失败重试期间手机 status 不再出现短暂 ended=true

- **0.3.34 / build 70**：修复「播着播着又断开」——0.3.33 把手机 15 秒无轮询（锁屏/切后台）误判为断开，导致本集播完不自动续集并关窗；已移除轮询断开判断，手机锁屏不影响自动续集；保留手机明确 Stop 时 0.4 秒关窗、空闲 4 秒回收窗口

- **0.3.33 / build 69**：手机端断开/停止后关闭电脑端播放窗口 —— ①果多 `Stop` 约 0.4 秒内关掉 mpv 窗口（之前 `--idle=yes` 空窗留 90 秒，现空窗 4 秒回收）；②手机暂停后 15 秒无请求 → 自动 Stop 关窗；③手机锁屏/切后台不打断当前集，但播完本集不再自动续集并 4 秒后关窗；手机仍在轮询时自动续集照旧

- **0.3.32 / build 68**：修复果多投屏画面静止/断开后卡死 —— ①显示器休眠时启动 mpv 会卡死在 `MacCommon.swapBuffer()`（日志证据：11:30:55 投屏时显示器在睡，11:30:58 才被 HID 唤醒，mpv 从此 time-pos 不动）；现在开始播放前若显示器在睡先 `IOPMAssertionDeclareUserActivity` 唤醒并最多等 4 秒，播放期间持有 `PreventUserIdleDisplaySleep`；②停止/断开时 mpv 2.5 秒不响应 `stop` 直接 SIGKILL（不再残留冻结 mpv 窗口）；③加载 4 秒无响应判定 mpv 卡死 → 报错 + SIGKILL + 果多自动重试本集（实测 SIGSTOP 模拟挂起后自动换新 mpv 播第 4 集）

- **0.3.31 / build 67**：①修复檐雀外置 mpv 投屏窗口不按「自动（屏幕 90%）」大小：`--autofit` 在 macOS 按 backing 像素计算，之前漏乘 backingScaleFactor（2x 屏自动 90% 只有 45%，实测 1512×949 屏竖屏视频 240×427 应为 480×854）；现小/标准/大/自动全部 ×backingScaleFactor 并 clamp 到可见区 90%；②修复手机果多播完一集就断开：自动切下一集期间 `/api/status` 保持 `ended=false/loading=true/playing=true`（不再有 `noMediaPresent` 空窗让手机误判结束），mpv 加载失败自动重试本集最多 2 次（保留进度）

- **0.3.30 / build 66**：桌面歌词默认外观对齐映匣 —— 默认字号 30、当前行白色 32% 未唱/100% 已唱（不再默认跟随专辑取色）、下一行 0.72×半粗 78% 白、无背景无发光无描边（仅柔和黑影）、不显示翻译行、窗口 760×150；新默认仅影响未自定义的用户；设置里新增「恢复映匣风格外观」一键预设（已有描边/发光/背景/翻译等自定义会保留，除非点该按钮）

- **0.3.29 / build 65**：锁定桌面歌词（点击穿透）后不再显示灰色半透明背景底板，与映匣一致；未锁定时仍按「背景」设置显示

- **0.3.28 / build 64**：桌面歌词对照映匣移植 5 项体验 —— ①超长句「先停一下再按到下句剩余时间匀速横向滚动」（Reduce Motion 缩小适配；歌名同样支持）；②窗口改 `NSPanel(.nonactivatingPanel)` + `.ignoresCycle`，拖动/点击歌词不再激活檐雀抢焦点；③悬停显示暗色底板与「锁定（点击穿透）/关闭」按钮；④换句 0.25s 淡入过渡、播放前显示歌名、下一句自动跳过空白/背景/同秒行、翻译与下一行支持缩字；⑤「暂停时隐藏」改为暂停 1.5 秒后淡出，继续播放立即恢复；「鼠标划过隐藏」默认关闭以便悬停操作（设置项保留）

- **0.3.27 / build 63**：设置页「手机投屏」下方始终显示果多取流核心插件状态与版本：已安装显示 `v1.5.1 已安装`（可一键更新）、未安装显示安装按钮、下载/安装/失败实时显示

- **0.3.26 / build 62**：设置页精简 —— 投屏协议收成一个「手机投屏（云视听小电视 / 果多）」开关（内部同时启用 NVA 与 GuoDuo）；删除「高级设置」折叠与单独协议开关；取流核心状态只在缺失/安装/失败时显示；Google Cast 保持独立开关

- **0.3.25 / build 61**：修复果多旧配对「请重新连接这台电脑」并隐藏搜索设备 —— needPassword=false 时不强制校验持久 Bearer token（手机首次 Bonjour 发现/重装清钥匙串后无 token/旧 token 被 401）；无密码模式直接放行，旧配对恢复、手机 DTVFinder 正常刷新/发现

- **0.3.24 / build 60**：修复手机果多仍搜不到 —— 果多手机版普通投屏不扫 SSDP/Bonjour，而是扫 /24 固定端口 `[49152,49153,49154,9958,7676,52323,38400]` 读 description.xml；檐雀默认端口改为固定 **49152**（幕投 49153 同机可并存），旧配置随机端口自动迁移，端口被占优先在固定端口内切换；SSDP 应答对齐 tvbox-silicon（只回单个 `atvbilibili&` 包 + `X_DLNACAP`）

- **0.3.23 / build 59**：投屏开关统一 —— 设置里收成一个「果多 / 云视听小电视投屏」开关（同时启用 NVA 基础投屏 + 果多完整协议，高级设置保留单独开关）；缺 `lvguo-core` 自动后台安装，失败/离线时 NVA 基础投屏照常可用并显示状态可重试；插件就绪后自动启用果多遥控/选剧/进度；插件安装/卸载自动重启投屏服务

- **0.3.22 / build 58**：修复手机果多/投屏搜不到 —— 对齐 tvbox-silicon/云视听小电视的 SSDP 发现（NVA 开启时 M-SEARCH 增发 `USN: uuid:atvbilibili&<uuid>::upnp:rootdevice`、广告 `NirvanaControl:3`、B站设备描述字段），开启果多协议自动同时开启 NVA；其余同 0.3.21

- **0.3.21 / build 57**：修复央视 6 套等跳转源被丢弃 —— 直播插件 `eaves-live` 升级 **1.1.2**（验证 m3u8 按 curl `-L` 跳转后的最终 URL 解析相对分片，`legacy-live.m3u8` 线路优先保留，CCTV-6 恢复 `69.30.245.50` 首位）；点「更新直播源 / 立即寻找新源」会自动把插件更新到 1.1.2 后再执行

- **0.3.20 / build 56**：修复部分机器点「立即寻找新源」没有反应 —— 旧版/未安装直播插件时自动安装或更新 `eaves-live` 1.1.1 后再寻找；寻找失败在直播源面板显示明确错误提示（不再静默秒退）；插件版本仍为 1.1.1

> GPLv3 衍生作品改动记录（相对 Boring Notch 基底）。

## v0.3.19（2026-12-26 直播源调优：只留央视/卫视）
- 电视频道**只保留央视和卫视**：插件按频道名严格过滤（CCTV 数字频道 / CCTV-4K/8K / CGTN*、名称含「卫视」），地方台、港澳台、CETV、影视剧、付费频道不再出现；过滤在验证前，速度更快
- 自动发现调优：每次最多新增 4 个自动源、每仓库最多 2 个源（README 2 条链接 / 根目录 1 个文件）、候选源至少 3 个央视/卫视频道才收录、内容重合 ≥90% 的重复源去重
- 配套 `eaves-live` 插件 **1.1.1**（已发布）：实测发现 11s（+4 源），更新从 296s / 1366 频道降到 57s / 95 频道（央视 51、卫视 44，其它 0）
- 版本 0.3.19 / build 55

## v0.3.18（2026-12-26 自动联网寻找直播源）
- 电视直播新增 **自动联网寻找新源**（默认开启，每 7 天一次）：更新直播源时若距上次发现满 7 天，先调用 `eaves-live discover` 再更新；可在 直播源管理 →「立即寻找新源」手动触发
  - 来源：官方精选目录 `live-catalog.json` + GitHub 近 30 天更新的中文直播源仓库（README / m3u 列表链接，解析出 ≥5 条频道才收录，最多 12 候选源）
  - 只有经过现有验证流程（≥1 个可用频道）才保留；连续 2 轮 0 命中/抓取失败的自动源自动停用
  - 直播源弹层源列表新增 `目录` / `自动发现` / `已停用` 徽标；显示上次寻找统计（新增/忽略数）；删除自动源会记住不再加回
  - 管理窗口发现阶段显示「正在寻找新源…（目录/GitHub）」进度
- 配套 `eaves-live` 插件 **1.1.0**（已发布）：新增 `discover` 子命令、按源命中统计 `lastHits/failures`、官方目录 JSON
- 修复：`discover` 子进程同样设置 `EAVES_LIVE_DIR` 指向本 App 的 Live 目录
- 版本 0.3.18 / build 54

## v0.3.17（2026-12-26 直播源更新保护 + 本地文件导入）
- 修复/加固电视直播插件（live）的更新机制：
  - 更新前自动备份 `channels.json.bak`；本轮验证到 0 个频道且旧列表非空时自动恢复旧列表，管理窗口显示橙色提示；新结果比旧少一半以上也提示并保留备份
  - 抓取源失败的 `WARN` 输出合并进日志（不再丢弃 stderr）；插件异常退出码也会提示
  - 默认直播源补上 `best-fan`（镜像 + 原始地址互为备份），默认更新从约 45 个频道（央视 3、卫视 0）提升到约 100 个（央视 20、卫视 34、地方 40、港澳台 8）；原样未改的老默认订阅自动升级
- 直播源管理弹层新增可见的 **「选择文件…」** 按钮（系统文件面板导入本地 `.m3u` / `.m3u8`，自动用文件名命名）；手动填本地路径未填名称时也用文件名兜底
- 配套 `eaves-live` 插件 1.0.1：0 频道结果不再覆盖旧 `channels.json`，退出码 2；插件默认源同步补 best-fan
- 版本 0.3.17 / build 53

## v0.3.16（2026-12-24 果多观看进度上报）
- 新增：果多（GuoDuo）投屏播放时通过 lvguo-core `progress.report` 上报观看进度（每 10 秒一次 + 起播/暂停/拖动/切集/停止时立刻上报）
  - Mac 上扫码登录红果账号时同步红果云端 → 手机端果多「继续观看」/观看记录可见，从手机接着看
  - 未登录（游客）时只写本机核心历史
- 版本 0.3.16 / build 52

## v0.3.15（2026-12-24 果多投屏播完自动续播下一集）
- 修复：果多（GuoDuo）投屏短剧一集播完（一集约 60–130 秒）后 mpv 进入 idle、窗口自动关闭且手机端 `/api/status` 一直显示未结束：
  - DLNACore 新增 `onMediaEOF` 钩子（`ingest(.eof)` 回调）
  - GuoDuoService 收到自然 EOF 后自动 `playNext()`（含季末跳下一季第 1 集，遵循 autoplay 开关）；最后一集/关闭自动连播时 `/api/status` 正确返回 `ended: true`
  - `Cast/guoduo-token` 写入前自动创建目录
- 版本 0.3.15 / build 51

## v0.3.14（2026-12-24 果多 TV 协议 + 电视直播插件 + lvguo-core 插件化）
- **果多 TV（GuoDuo）协议接收端**：Bonjour `_guoduo._tcp` 发布 + 手机版果多接口（pair/status/play/control/remote/detail 等），可被发现、投到 Mac、手机当遥控器；换集/换季（季末自动跳下一季）。配套插件 `lvguo-core` v1.5.1（GPL-3.0，Amor5207/lvguo-core 上游 dylib，按需下载）
- **果多 P2**：浏览/搜索/详情/分季接口、清晰度+倍速控制、弹幕转 ASS 字幕、扫码账号登录窗口
- **电视直播插件（live）**：新 CLI `eaves-live` —— 自动发现 6 个公开 IPTV 源（iptv-org 中国/香港/台湾、YanG-1989、vbskycn、Kimentanm）+ 自定义源，频道名归一化合并多路，并发验证（m3u8+首分片+二进制判定+ffprobe 清晰度），按 央视/卫视/地方/港澳台 分组写 channels.json（约 750 候选 → 约 410 可用频道，约 40s）；每 24h 自动更新
- **灵动岛「电视直播」下拉选台**：插件安装且启用后在投屏面板显示，按分组二级菜单选台播放；底部「更新直播源」「直播管理…」；未安装/未启用隐藏
- **直播管理窗口**：更新进度、分组筛选+搜索+频道预览、顶栏「订阅管理…」（源开关/自定义源增删/自动更新开关）「源文件」「数据目录」；设置→投屏→协议加「电视直播（Live TV）」开关（开启未装自动下载安装），插件行「直播管理/移除」
- 删除旧版设置页 Live channels M3U8 编辑区（LivePlaylist），旧 live.m3u8 自动迁移为自定义源
- 插件目录扩充：`updater/plugins.json` 新增 `lvguo-core` 1.5.1（4.4 MB）与 `live` 1.0.0（78 KB），均已发 GitHub Release（plugin-lvguo-core-1.5.1 / plugin-live-1.0.0）
- 修复外部 mpv 窗口超屏（--autofit 单位为点，clamp 90% 可见区）+ 启动清理孤儿 mpv
- 投屏 / 电视直播播放期间自动隐藏「桌面逐行歌词」窗（停播后恢复）
- 本地化补全：协议区说明、菜单栏「电视直播管理…」等
- 版本 0.3.14 / build 50

## v0.3.13（2026-12-24 验证码插件真机修复：短信 / 邮件源 + 关键词扩充兜底）
- 短信源：真机发现 `~/Library/Messages` 的 FSEvents 对 imagent 写 `chat.db-wal` 不派发 → `MessagesMonitor` 加 1s 轮询兜底（stat `chat.db/-wal/-shm` 签名变了才查库，空闲零 SQL；FSEvent 快路径保留）
- 通知源：`NotificationMonitor.pollTick` 水位未就绪时每 2s 尝试补建（无 FDA 启动后授权不用重启）
- 邮件源三连修：本地化邮箱名（`收件箱.mbox` 等）识别 + 排除垃圾箱/已删除/草稿/已发送；Subject RFC 2047 解码 + 主题正文合并；htmlToText 空白归一化
- 关键词扩充到 24 个（校验码 / 验证代码 / 动态码 / 安全码 / 确认码 / 登录码 / 激活码 / verify code / confirmation code / one-time code / passcode / OTP…）；无关键词时时限短语兜底（分钟内有效、秒内有效、expires in、valid for 等，可关）
- 4 位数字与字母数字混合验证码（正则本来支持，补测试）
- 老用户关键词表一次性迁移（把新默认关键词并进已存 Defaults 列表）
- 版本 0.3.13 / build 49

## 未发布 — 图标/资源清理
- 审查全 App 图标引用：AppIcon/AppIcon.icns/welcome logo2/设置图标选择器 均为新图标 ✓
- 删除未使用的旧品牌资源：`logo.imageset`（256-mac 1.png，旧 logo）、空 `defaultmusic.imageset`（`chrome.imageset` 仍被 DownloadView 的 `Image(.chrome)` 使用，保留）
- 菜单栏图标为 SF Symbol `sparkle`（非旧品牌图形）；投屏网页/DLNA 描述无旧图标

## v0.3.11（2026-12-23 移除上下滚动手势）
- 取消钩子区的垂直手势（下滑打开 / 上滑关闭）：`PanGesture` 的窗口级 ScrollMonitor 会抢走滚动事件，导致笔记/待办/文件架等可滚动 tab 一滚动就误触刘海
- 删除 `.panGesture(.down/.up)`、`handleDownGesture`/`handleUpGesture`、`gestureProgress` 缩放与对应 HUD/标题透明度联动；清理 `closeGestureEnabled` 键与设置里的「Close gesture」开关
- 保留横向手势（展开左右切 tab / 收起左右切歌）与灵敏度滑块；设置 footer 文案与简体中文本地化同步更新
- 版本 0.3.11 / build 47

## v0.3.10（2026-12-23 图标内发光增强 + 全程序图标统一）
- 「深蓝白雀」内发光增强（双层径向柔光，外层蓝晕 + 中心亮核），暗底上层次更明显
- 同步替换 `logo2` 素材：欢迎页（WelcomeView）与 设置→高级→App icon 预览不再是旧图标
- 确认：Dock/Finder/About/通知使用 AppIcon.appiconset（新图标）；菜单栏仍是 SF 符号 sparkle（模板单色图标，非旧品牌图）
- 版本 0.3.10 / build 46

## v0.3.9（2026-12-23 图标定稿「深蓝白雀」）
- 改用 C 案「深蓝白雀」：深靛蓝渐变 + 柔光晕 + 象牙白麻雀（琥珀色短喙）+ 象牙白檐线，最克制的 macOS 暗色图标气质
- `Scripts/eavesparrow_icon.py` 同步为 C 案生成脚本（只生成 C）
- 版本 0.3.9 / build 45

## v0.3.8（2026-12-23 图标改版：张嘴唱歌 + 墨月 + 白色音符音波扩散）
- 背景由淡暖日轮改为**墨色圆月**（纯平高对比，解决发虚/不够清澈）
- 麻雀**张嘴**（上下喙分开成歌唱态），朱红剪影更醒目
- 音符改为**更小的纯白音符（无描边）**，沿 3 圈同心音波弧线从喙口向外扩散（每圈 3 枚，含 ♪ ♩ ♫）
- 版本 0.3.8 / build 44

## v0.3.7（2026-12-23 图标改为白色散乱小音符）
- 图标 B 案音符改为 4 枚散落的小白音符（♪ ♫ ♩ ♪，白色填充 + 细墨色描边，带轻微投影感），从喙前向右上方散开
- 源脚本同步 `Scripts/eavesparrow_icon.py`
- 版本 0.3.7 / build 43

## v0.3.6（2026-12-23 图标音波改音符）
- 图标 B 案把喙边三道音波换成墨色连梁八分音符 ♫（靠近喙尖、淡暖日轮右上），更简洁也更有「檐雀会唱歌」的辨识度
- 同步更新 `Scripts/eavesparrow_icon.py`（音符版）
- 版本 0.3.6 / build 42

## v0.3.5（2026-12-23 全新应用图标「宣纸朱雀」）
- 换掉老版极光环/星点/声波堆叠图标，改为「宣纸底 + 墨色飞檐 + 朱红麻雀 + 三道喙边音波 + 淡暖日轮」，1024 自带 macOS squircle 容器
- 麻雀轮廓采用真实家麻雀剪影基底（PhyloPic Passer domesticus，CC0 by Andy Wilson），修正上一版“圆球小鸡”不像麻雀的问题
- 图标源脚本 `Scripts/eavesparrow_icon.py` + 剪影素材 `Scripts/icon_assets/sparrow_mask.png`
- 版本 0.3.5 / build 41

## v0.3.4（2026-12-23 修复展开后整体发虚）
- 根因：ContentView 根节点常驻 `.compositingGroup()` + `.scaleEffect(1)`：SwiftUI 把整棵视图树离屏栅格化后再放大（Retina 屏上所有模块文字发虚/不够清澈）
- 修复：仅在手势缩放进行中（`gestureProgress != 0`）才启用 compositingGroup + scaleEffect，静止时走原生分辨率渲染
- 顺带：上滑关闭手势被 `preventNotchClose` 拦下时也复位 `gestureProgress=0`，避免刘海卡在半缩放状态
- 版本 0.3.4 / build 40

## v0.3.3（2026-12-23 修复剪贴板列表滚轮滚动导致刘海收起）
- 原因：`PanGesture` 本地滚轮监视器把剪贴板列表的滚轮事件当成「向上滑手势」→ 触发 `handleUpGesture` 收起刘海
- 修复：展开的剪贴板 tab 禁用上下关闭 / 左右切页的手势（`suppressScrollWheelPanGestures`）；其他 tab 与收起态的滑动/媒体切换不受影响
- 版本 0.3.3 / build 39

## v0.3.2（2026-12-23 权限中心文案跟随语言设置）
- `PT.isZH` 改用 `L.current`，设置里手动切换语言（或跟随系统）时，权限中心动态文案与 App 其余部分保持一致
- 版本 0.3.2 / build 38

## v0.3.1（2026-12-23 剪贴板设置补全中文本地化）
- 设置 → 剪贴板 新增的 29 条文案全部补上简体中文翻译（记录剪贴板历史/行为/搜索模式/排序/忽略 App/忽略正则/忽略通用剪贴板/忽略下一次复制/清空含置顶确认等），与现有界面语言保持一致
- 版本 0.3.1 / build 37

## v0.3.0（2026-12-23 剪贴板 Maccy 风格大升级）
- **自动粘贴**：设置「Paste automatically after Enter」；剪贴板内 `⌥↩` 复制并粘贴、`⌥⇧↩` 无格式粘贴（CGEvent 注入 ⌘V，需辅助功能权限，未授权自动弹窗提示）
- **全键盘操作**：焦点自动进搜索框；`↑↓` 选择、`↩` 复制并收起刘海、`⌥⌫` 删除、`⌥P` 置顶、`⌥1…9` 直选置顶项；行内选中高亮 + 自动滚动；右键菜单（复制/粘贴/无格式粘贴/置顶/查看详情/删除）
- **置顶升级**：置顶自动分配 `⌥1…9` 按键并在行内显示徽章；重复复制同内容不再丢失置顶与首次时间（继承 pinned/pinKey/date/copies）
- **富文本保真**：捕获文本时同时存 HTML/RTF 载荷（上限 1.5MB），写回按类型还原；无格式粘贴只写纯文本；行内有富文本标记
- **搜索增强**：精确 / 模糊 / 正则 / 混合 四种模式（设置切换）+ 命中高亮；搜索范围含全文 + 文件路径 + 图片 OCR 标题；图片用 Vision OCR 生成可搜索标题
- **忽略与隐私**：忽略 App 列表（从运行中 App 添加）/ 仅记录白名单 / 忽略正则 / 忽略通用剪贴板开关 / 「忽略下一次复制」按钮 / 顶栏暂停记录按钮（已暂停徽章）
- **元数据与排序**：记录来源 App（行内显示图标）、复制次数 `×N`、首次/最近时间；排序可选 最近使用 / 最早复制 / 复制最多
- **预览**：右键「查看详情」——长文本全文滚动、图片大图 + OCR 文本、文件路径列表（可选中复制）
- **性能**：图片 PNG 编码 + OCR 移后台队列；items.json 去抖后台写盘；11 行缩略图降采样 + NSCache，不再每次渲染读盘；图片删除走后台
- 设置 → 剪贴板 全面重做：采集 / 行为 / 忽略 App / 忽略正则 / 历史（清空保留置顶、全部清空含置顶二次确认）/ 存储
- 版本 0.3.0 / build 36

## v0.2.18（2026-12-23 线程 / 内存泄漏审计修复）
- 修复 `JSONLinesPipeHandler.close()` 时未 resume 正在等待的 continuation → processJSONStream Task 永久挂起（泄漏 continuation + pipe handler）；新增 `pendingRead` + `finishRead` 保证恰好 resume 一次（EOF/close 竞争安全）
- 修复 `NowPlayingController.deinit` 在主线程（可能）同步 `process.waitUntilExit()` → 终止与等待移到后台队列；移除 setup 里重复的同步 `reapStaleAdapters()`（已由 MusicManager.init 后台异步执行）
- 修复 `LibMPVEngine.shutdown()` / `MPVProcessEngine.shutdown()` 用 weak self 排异步 teardown → hot-swap 时引擎可能被提前释放导致 teardown 不执行（mpv 实例/子进程/窗口泄漏）；改强持有直到 teardown 完成
- 修复 libmpv render 更新回调：teardown 前 `mpv_render_context_set_update_callback(rc, nil, nil)`，回调内 async 用 weak 捕获，避免 free 后回调到已释放引擎（UAF 风险）
- `CastService` 的 cast-receiver 日志 FileHandle 在退出/停止时关闭（不再每次 start 泄漏一个 fd）
- 审计其余项（Timer/DispatchSourceTimer/事件监视器/通知观察者/HTTPServer/SSDP/LocalSend/NVA 线程、消息与缓存上限、ThumbnailService LRU、AudioCache/PhotoCache 文件上限、ClipboardMonitor 历史上限）均正常
- 版本 0.2.18 / build 35

## v0.2.17（2026-12-22 文件架右键：移动到… + 修复保存到…卡顿/无法操作文件夹）
- 新增右键「**移动到…**」：选目标文件夹后把原文件移动过去（移动成功后从文件架移除条目；重名自动加序号；结果通知）
- 修复「保存到…」：原来在 NSMenu 的模态事件循环里直接 `runModal()` 开 NSOpenPanel → 嵌套模态导致系统卡顿、面板无法进入/选择文件夹；改为先排到主循环 + `panel.begin` 异步面板 + `NSApp.activate`，可正常双击进入子文件夹 / 新建文件夹
- 文件拷贝/移动改为后台队列执行（不再在 MainActor 上同步 copyItem，大文件不卡界面）；安全作用域在后台成对 start/stop
- 记住上次目标文件夹（UserDefaults `eavesSparrow.shelf.lastDest`），默认 Downloads；已在目标文件夹的文件跳过并提示
- 版本 0.2.17 / build 34

## v0.2.16（2026-12-22 文件架工具栏调整 + 一键清空）
- 工具栏顺序调整为：接收 · 发送 · 互传 · 消息 · 清空
- 新增「清空」按钮：一次性移除文件架上的全部暂存条目（同时清理临时副本数据，不删除原文件；空架时禁用）
- `ShelfStateViewModel.removeAll()` 供清空使用
- 版本 0.2.16 / build 33

## v0.2.15（2026-12-22 文件架：自选文件发送 / 拖拽自动发送 / 紧凑布局）
- **发送不再强制全选**：发送 popover 顶部新增「要发送的文件 (n/m)」勾选清单（默认=当前选中项；单个文件默认勾选；多个且未选→全部未勾，附 全选/全不选），设备行显示将发送数量，未勾选时禁用
- **拖拽自动发送**：把文件拖到「发送」按钮 = 直接发给第一台在线设备；把文件拖到 popover 的某个设备行 = 只发给那台设备（拖拽悬停高亮）；文件可来自 Finder 或文件架
- **文件架紧凑化**：卡片宽度 105→82、图标 56→42、字号 12→10.5、上下留白收紧；工具栏从覆盖层改为独立一行（不再压住文件卡片）；发送状态从底部悬浮胶囊改为布局内的细状态行（不再遮盖文件名）
- 版本 0.2.15 / build 32

## v0.2.14（2026-12-22 发送 popover / 菜单期间不再收起刘海）
- 修复：点「发送」打开设备 popover 后鼠标一移刘海就收起、无法选设备 → 复用 `SharingStateManager.beginInteraction()/endInteraction()` 在 popover 展示期间阻止刘海自动收起；关闭 popover 后自动恢复（鼠标不在刘海上则随即收起）
- 右键菜单 / 快捷发送的设备菜单（NSMenu）打开期间同样保持刘海展开（`NotchHoldMenuDelegate`）
- 修复设备地址端口显示 `53,317`（Text 的 Int 插值带千分位）→ `Text(verbatim:)`
- 版本 0.2.14 / build 31

## v0.2.13（2026-12-22 文件架：LocalSend 快捷发送 + 拖拽修复）
- 文件架工具栏拆成「发送」（paperplane）与「接收」（原 Quick share 开关改名，绿点=正在接收）
- 「发送」popover：在线 LocalSend 设备列表（点击发送选中/全部文件）、发送进度与结果、自动开启 LocalSend 并多播搜索、可把文件拖到发送按钮或 popover 上直接发出
- 条目 hover 右上角出现 ↑ 快捷发送按钮：只有 1 台设备直接发，多台弹设备菜单；右键菜单新增「发送到手机（LocalSend）」子菜单（含重新搜索）
- 快捷发送不再强弹消息窗口（sendFiles 加 showMessagesWindow 参数，默认仍弹出）
- 拖拽修复：拖到 Finder/其它 App **只允许 copy**（不再可能把原文件 move 走）；源文件丢失/被移动时不再伪造文件拖拽，改为通知提示并跳过
- 版本 0.2.13 / build 30

## v0.2.12（2026-12-22 移除刘海摄像头镜像）
- 移除「启用镜像」功能（不实用）：删除 `WebcamManager.swift`、`WebcamView.swift`、刘海头部镜像按钮、主页镜像预览、设置 → 外观里的「Enable mirror / Mirror shape」、相关 Defaults 键（`showMirror`/`mirrorShape`）、`MirrorShapeEnum`
- 权限中心去掉「相机」一项（不再申请相机权限）；移除 `NSCameraUsageDescription` 与 camera entitlement
- 版本 0.2.12 / build 29

## v0.2.11（2026-12-22 插件体验收尾）
- 插件下载带**进度百分比**（URLSessionDownloadDelegate，设置页显示进度条 + %）
- 插件**更新检查**：设置页打开时对比 `plugins.json` 版本，已安装且有新版 → 「有新版本 vX.Y.Z」+「更新」按钮（更新不强制切换当前播放器/开关）
- 插件 zip 解压前校验收到的条目不含绝对路径 / `..` 穿越（拒绝不安全压缩包）
- 清掉 `useMusicVisualizer` 死键与不可达的 else 分支（`ContentView` 始终用本地 AudioSpectrum），删除只剩空壳的 `LottieAnimationView.swift`
- 版本 0.2.11 / build 28

## v0.2.10（2026-12-22 插件化后的收尾与文案一致性）
- 移除 `AppModel.start()` 里重复的 cast-receiver orphan 清理（`startIfNeeded` / `CastService.start` 已各做一次）
- 内嵌播放器插件缺失回退时弹通知提示（外部 mpv／浏览器），不再只写日志
- 移除/停用 Google Cast 插件时的文案改为插件化措辞（不再说「此版本不包含」）
- 卸载插件时自动收尾：卸 libmpv 若正在用内嵌 → 自动切外部 mpv / IINA / 浏览器；卸 cast-receiver 若开着 Google Cast → 自动关闭
- README / THIRD-PARTY 同步：去掉 Lottie、更新签名说明（自签证书）、补插件机制与 `build_plugin.sh`
- 设置 → 投屏 协议说明更新为「Google Cast 接收器为按需插件」
- 版本 0.2.10 / build 27

## v0.2.9（2026-12-22 本地播放器自动发现增强）
- 外部 mpv 探测范围扩展：MacPorts（/opt/local/bin）、~/bin、~/.local/bin、~/Applications/mpv.app、/Applications/mpv.app，手动路径支持 `~` 展开
- IINA 探测加 LaunchServices（`NSWorkspace.urlForApplication(withBundleIdentifier: "com.colliderli.iina")`），装在任何位置/改名也能找到
- 设置 → 投屏 → 播放器：选中外部 mpv / IINA 时实时显示检测结果（✓ 已检测到 + 路径 / ⚠️ 未检测到 + 安装提示）
- 版本 0.2.9 / build 26

## v0.2.8（2026-12-22 插件化：libmpv / cast-receiver 按需下载）
- **内嵌播放器 libmpv**（63MB → 插件 26MB zip）改为可选插件：主程序不再链接 `-lmpv`、不再内置 dylib；运行时 `dlopen` 加载 `~/Library/Application Support/EavesSparrow/Plugins/libmpv/libmpv.2.dylib`（`MPVAPI.swift` 18 个函数指针动态绑定）；未安装时自动回退外部 mpv/浏览器
- **Google Cast 接收器 cast-receiver**（17MB → 插件 8.8MB zip）同样改为插件（`Plugins/cast-receiver/cast-receiver`）
- **一键安装**：设置 → 投屏 → 播放器/协议里点「下载并启用」→ `PluginInstaller` 读 `https://zlizpro.github.io/eaves-sparrow/plugins.json` → 下载 → sha256 校验 → 解压安装 → 自动切换到内嵌播放器 / 自动打开 Google Cast（无需重启）；已安装显示 v1.0.0 + 移除
- 插件源：GitHub Release `plugin-libmpv-1.0.0` / `plugin-cast-receiver-1.0.0`；脚本 `Scripts/build_plugin.sh [all|libmpv|cast-receiver] <ver>`（生成 zip + 更新 `updater/plugins.json`）
- 应用体积：93MB → ~21MB（zip ~43MB → ~11MB）
- 版本 0.2.8 / build 25

## v0.2.7（2026-12-22 瘦身：strip + 移除 Lottie + 死代码清理）
- Release 配置开 `DEPLOYMENT_POSTPROCESSING = YES` → 构建时 strip 主二进制（20.1MB → ~8MB）
- 移除未上线且不可达的「自定义 Lottie 动画」功能：删 Lottie.framework 依赖（airbnb/lottie-spm）、`LottieView.swift`、设置里 Custom vizualizers 段、`CustomVisualizer` 模型与 `customVisualizers`/`selectedVisualizer` 默认键（-4.6MB）；默认动画继续用本地 SwiftUI 律动条
- 删除 0 引用的死文件：`menu/StatusBarMenu.swift`、`helpers/Clipboard+Content.swift`、`components/BottomRoundedRectangle.swift`、`utils/Logger.swift`、`metal/visualizer.metal`
- 版本 0.2.7 / build 24

## v0.2.6（2026-12-22 默认律动动画改本地）
- `LottieAnimationContainer` 在未选择自定义动画时不再从 `assets9.lottiefiles.com` 远程拉 Lottie JSON，改为本地 SwiftUI 绘制的 4 根律动条（TimelineView，暂停时冻结，离线可用、无网络/解码开销）；自定义动画（用户自选 URL）仍走 LottieView
- 版本 0.2.6 / build 23

## v0.2.5（2026-12-22 孤儿 mediaremote-adapter 清理）
- 同样的问题也存在于 Now Playing 读取辅助进程：`/usr/bin/perl mediaremote-adapter.pl … stream` 在 App 被强杀/崩溃后变成 PPID=1 孤儿（实测发现 5 个残留、每个 ~16MB ≈ 85MB RSS）
- `NowPlayingController.reapStaleAdapters()` 启动时（MusicManager.init + setupNowPlayingObserver）用 `pgrep -P 1 -f mediaremote-adapter.pl` 清理孤儿
- 版本 0.2.5 / build 22

## v0.2.4（2026-12-22 资源占用修复）
- **内嵌 libmpv 懒初始化 + 空闲释放**：`LibMPVEngine` 不再在「开始投屏」时就 `mpv_create/mpv_initialize` + 起事件线程；第一次 `load()` 才创建，播放结束空闲 90s（`EAVESSPARROW_LIBMPV_IDLE_SECS` 可覆盖）后释放实例/renderCtx/窗口，下次 load 重建。实测空闲线程 18→11，load 时 31→播完 11
- **孤儿 cast-receiver 清理**：App 崩溃/被强杀后残留的 Go cast-receiver（PPID=1）会在下次启动（`CastService.reapStaleReceivers()`，`startIfNeeded`/`start`/`startCastIfNeeded`）被 SIGKILL 清掉，不再长期占用 TCP 8009~8020 + mDNS 5353
- **SSDP 降频**：`ssdp:alive` 广播 3s→12s（max-age 66s 下仍富余）；网卡变更检测 3s→10s；`M-SEARCH no match` 日志节流到 1 次/分钟（原来每条局域网探测都同步写盘）
- **ThumbnailService**：缩略图内存缓存加 LRU 上限 100（原先只进不出）
- **NVAManager**：无客户端时改为信号量 wait（最长 5s）而不是 100ms 空转
- **MinimalFaceFeatures** 眨眼定时器：现在每次 onAppear 先 invalidate 旧的，onDisappear 停止（原先每次出现都叠加一个永不释放的 repeating Timer）
- **Log**：启动时 seekToEnd 追加（不是从偏移 0 覆盖），文件 >5MB 归档为 `.old`；删除未使用的 `AppDelegate.timer`

## v0.2.3（2026-12-22 投屏面板美化）
- `CastPanelView` 视觉改版（功能/布局骨架不变）：
  - 状态行：设备名不截断 + 「接收中」绿胶囊 + 地址 mono 12pt 可点复制（⧉）+ 红色按钮收敛为 bordered red
  - 左卡：圆角 14 渐变卡 + 空态图标/标题/提示/协议徽章（DLNA · Google Cast · NVA）；投屏中卡 68pt 封面 + 进度 + ghost 按钮
  - 右侧：小标题「接收设置」+ 行标签 13.5pt + 统一 160×30 自定义下拉（白 8.5% 底、圆角 9、chevron）
  - 悬浮「投屏」气泡在投屏面板打开时不再显示（HoverTipModifier 加 enabled）
- 版本 0.2.3 / build 20

## v0.2.2（2026-12-22 权限根治：稳定签名 + 辅助功能/自动化修复）
- **稳定代码签名身份**：不再 ad-hoc（DR=cdhash，每次 rebuild TCC 权限全失效）。改用自签 Code Signing 证书「Eaves Sparrow Signing」（`~/.config/eavesparrow/signing/`，本机钥匙串已信任）；`CODE_SIGN_STYLE=Manual` + `CODE_SIGN_IDENTITY=Eaves Sparrow Signing`（pbxproj 两 target 两配置）；DR 变为 `identifier "com.zliz.eavesparrow" and certificate leaf = H"7d52…"` → 跨版本权限保留
  - `Scripts/release.sh`（`SIGN_ID` 可覆盖）与 GitHub Actions release.yml（secret `SIGNING_CERT_P12_BASE64` / `SIGNING_CERT_PASSWORD` 导入临时 keychain）同步
  - 注意：从 ad-hoc 升到签名版属一次性换签名，需重新授权一次
- **辅助功能改主进程判定**：`XPCHelperClient.isAccessibilityAuthorized / requestAccessibilityAuthorization / ensureAccessibilityAuthorization` 改为主进程 `AXIsProcessTrusted()` / `AXIsProcessTrustedWithOptions(prompt:true)`（之前走 XPC helper → 授权给了 `EavesSparrowXPCHelper`，主 App 建 CGEvent tap 仍无权限）
- **自动化权限接入权限中心**：新增 `AutomationPermission.swift`（`AEDeterminePermissionToAutomateTarget` 查 Notes/Music 状态；目标 App 未运行返回 -600 时先 `open -g -b` 启动再请求）；PermissionsCenter 的 automation 现在可显示真实状态、可点「开启」弹系统授权框、纳入「一键开启」
- **本地网络**：权限中心加「触发授权」按钮（发 SSDP M-SEARCH）
- 版本 0.2.2 / build 19

## v0.2.1（2026-12-22 清理改名遗留）
- 修数据目录分叉：`ShelfPersistenceService` 与 `LyricsManager` 之前写的是小写 `Application Support/eavesparrow/`（旧代码里本来就是小写 yanque），改为 `EavesSparrow/`；`SandboxMigration` 新路径同步；`AudioTagWriter` Vorbis vendor 改 `EavesSparrow`
- `updater/appcast.xml` 标题 `檐雀 (Yanque) Updates` → `檐雀 (Eaves Sparrow) Updates`（旧条目的 Yanque-0.1.x.zip 链接保持不动，仍指向历史资产）
- 版本 0.2.1 / build 18

## v0.2.0（2026-12-22 技术名统一 EavesSparrow）
- 技术标识全部从 Yanque/yanque 改为 EavesSparrow/eavesparrow：
  - Bundle ID：`com.zliz.eavesparrow`（XPC helper：`com.zliz.eavesparrow.EavesSparrowXPCHelper`）
  - App/可执行文件：`EavesSparrow.app`；Xcode 工程 `EavesSparrow.xcodeproj`；scheme/target `eavesparrow`；源码目录 `EavesSparrow/`
  - 数据目录 `~/Library/Application Support/EavesSparrow/`、日志 `EavesSparrowCast.log`、LaunchAgent `com.zliz.eavesparrow.login`
  - 发布资产名 `EavesSparrow-<版本>.zip`；私钥 `~/.config/eavesparrow/sparkle_private_key`；打包目录 `~/dev/eavesparrow-release`
  - 调试环境变量前缀 `YANQUE_*` → `EAVESSPARROW_*`
- 新增 `BrandMigration.swift`：新版本首次启动自动把旧 `Application Support/Yanque` 移到 `…/EavesSparrow`、旧偏好域 `com.zliz.yanque` 的键拷到新域、旧 LaunchAgent 移到新 label（实测：目录搬迁 + 26/31 个偏好键迁移成功，live.m3u8 等投屏数据完好）
- 移除「跳板仓库 zlizpro/yanque」同步（sparkle_appcast.py / release.sh / README），项目已不再需要旧 feed 地址
- 注意：bundle id 变了 → 系统权限（相机/日历/提醒/辅助功能/本地网络/通知）需要重新授权一次；旧版 0.1.15 无法通过 Sparkle 自动升到 0.2.0（身份不同），需手动下载安装一次
- 版本 0.2.0 / build 17

## v0.1.15（2026-12-21 修应用中心中文字名不生效的根因）
- 根因：Spotlight 的 Application importer 只有在「基础 CFBundleDisplayName == App 文件名（EavesSparrow）」时才采信各语言 InfoPlist.strings 的本地化名；之前 CFBundleDisplayName 直接写成「檐雀」≠ 文件名 EavesSparrow → 本地化名整体被忽略，只显示 EavesSparrow
- 改法：基础 `INFOPLIST_KEY_CFBundleDisplayName = EavesSparrow`（en 显示名由 en.lproj 给 Eaves Sparrow，zh-Hans 由 zh-Hans.lproj 给 檐雀），配合 0.1.14 的 LSHasLocalizedDisplayName + CFBundleLocalizations
- 实测：mdimport -t 输出 kMDItemDisplayName = {""=EavesSparrow, en="Eaves Sparrow", zh-Hans="檐雀"} ✓
- 版本 0.1.15 / build 16

## v0.1.14（2026-12-21 应用中心/Spotlight 显示中文名）
- Info.plist 补 `LSHasLocalizedDisplayName = true` 与 `CFBundleLocalizations`（同幕演/幕投的配置），让系统应用列表/Spotlight 用 zh-Hans 的 `檐雀` 名字而不是 `EavesSparrow`
- 版本 0.1.14 / build 15

## v0.1.13（2026-12-21 歌词自动执行勾选项）
- 菜单栏「歌词」子菜单改为可打勾的自动开关（歌词加载后自动执行）：
  - 自动保存到本地歌词文件夹（沿用原设置）
  - 自动保存 .lrc 到歌曲同目录（新键 lyricsAutoSaveBesideTrack）
  - 自动写入音乐文件标签（新键 lyricsAutoEmbedTag；同一曲目同一歌词只写一次，写前备份）
- 三个开关同时出现在 设置 → 歌词 → 导出歌词
- 手动动作（另存 .lrc… / 立即写入）仍保留在菜单下方
- 版本 0.1.13 / build 14

## v0.1.12（2026-12-21 修复日历/提醒事项权限无法弹出授权框）
- 原因：代码用 macOS 14 的 requestFullAccessToEvents / requestFullAccessToReminders，但 Info.plist 只有旧的 NSCalendarsUsageDescription / NSRemindersUsageDescription；缺少新键导致请求直接失败、不弹系统授权框（一键开启时只能跳去系统设置）
- 构建配置补上 `NSCalendarsFullAccessUsageDescription`、`INFOPLIST_KEY_NSRemindersFullAccessUsageDescription`
- 版本 0.1.12 / build 13

## v0.1.11（2026-12-21 修复「登录时启动」）
- 设置 → 通用 → 登录时启动：不再用 LaunchAtLogin 包（SMAppService 注册失败时静默吞错）
- 新的 LaunchAtLoginManager：先试 SMAppService.mainApp.register()，失败（ad-hoc 签名被系统拒绝）则写 ~/Library/LaunchAgents/com.zliz.eavesparrow.login.plist（/usr/bin/open -g -a <App>，RunAtLoad）
- 开关状态按「SMAppService 已启用 或 LaunchAgent 文件存在」读取；失败会弹提示并写日志
- 版本 0.1.11 / build 12

## v0.1.10（2026-12-21 文件架右键「保存到…」）
- 文件架右键菜单新增「保存到…」：弹文件夹选择面板，把选中的文件拷贝到该位置（重名自动加序号，支持多选），完成后发通知（点击通知回文件架）
- 版本 0.1.10 / build 11

## v0.1.9（2026-12-21 本地化补全）
- 文件架右键菜单（打开/打开方式/在访达中显示/快速查看/分享…/图像处理/移除背景/转换图像/创建 PDF/压缩/重命名/复制/拷贝路径/移除）改为按语言本地化，菜单项改用稳定 identifier（不再靠英文标题匹配动作）
- 文件架相关弹窗本地化：选择应用程序面板、重命名面板、转换图像对话框（格式/图像尺寸/压缩质量/按钮）、错误提示
- 相机权限弹窗（刘海镜像 / 摄像头）、Quick Share 选择文件面板、选择本地歌词文件夹按钮 本地化
- Localizable.xcstrings 补 14 条 zh-Hans：桌面歌词外观（字体/圆体/衬线体/等宽/楷体/文字颜色/描边/不透明度/背景胶囊）、歌词偏移、重置偏移、显示译文行、复制、选择
- 版本 0.1.9 / build 10

## v0.1.8（2026-12-21 文件传送弹消息窗口）
- 收到文件（手机网页传 / LocalSend）时弹出消息窗口（文件卡片可打开 / 访达）
- 发送文件成功（LocalSend 发出）时也弹出消息窗口
- 版本 0.1.8 / build 9（含 0.1.7 通知点击跳转）

## v0.1.7（2026-12-21 通知点击打开对应功能）
- 设置 UNUserNotificationCenter delegate（之前没设：点击通知只激活 App、不会跳转）
- 通知带 `eavesparrowTarget`：收到文件（网页/手机/LocalSend）→ 刘海「文件架」tab；消息/已发送文件 → 消息窗口；投屏相关（引擎错误/端口切换/启动失败/无 Cast 接收器/测试通知）→ 刘海「投屏」面板
- 点击通知会激活 App、打开刘海并 3 秒后自动收起
- 版本 0.1.7 / build 8

## v0.1.6（2026-12-21 投屏按钮悬停切换）
- 右上角投屏按钮（隔空播放视频）也支持鼠标悬停即切到投屏面板（同一开关 hoverSwitchTabs 控制）
- 版本 0.1.6 / build 7

## v0.1.5（2026-12-21 悬停切换标签页）
- 刘海上方的标签页（主页/文件架/剪贴板/待办/笔记）现在鼠标悬停即切换，不用点
- 新设置项 `hoverSwitchTabs`（默认开）：设置 → 通用 → 手势控制 →「鼠标悬停在标签上即切换」
- 版本 0.1.5 / build 6

## v0.1.4（2026-12-21 迎新页品牌收尾）
- 迎新页（Welcome）图标 `logo2` 从 13:30 的草稿换成正式 App 图标（与 AppIcon 一致）
- 迎新页底部 TheBoringTeam 签名图（改名后仍沿用旧图的 `eavesparrow.imageset`）删除，改为文字「檐雀 · Eaves Sparrow」
- 版本 0.1.4 / build 5（含 0.1.3 的 Hardened Runtime / LuaJIT 崩溃修复）

## v0.1.3（2026-12-21 修复 Release 版启动崩溃）
- 修复：Release 构建带 Hardened Runtime 但缺少 JIT 权限，内嵌 mpv 的 LuaJIT 脚本初始化时被系统 SIGKILL（Code Signature Invalid，启动约 4 秒崩溃）→ entitlements 增加 `com.apple.security.cs.allow-jit` 与 `com.apple.security.cs.allow-unsigned-executable-memory`
- 影响 v0.1.0 ~ v0.1.2 的 Release 包；v0.1.3 起正常
- 版本 0.1.3 / build 4

## v0.1.2（2026-12-21 发版脚本演练）
- 新增 `Scripts/release.sh` 一键发版（构建→校验版本→zip→appcast→同步跳板→推送 main+tag→等 Pages 校验 feed→gh release create→校验资产）
- `Scripts/sparkle_appcast.py` 写完 appcast 自动同步跳板仓库 `zlizpro/yanque`（`sync_bridge`，`--no-bridge` 可关）
- 功能与 v0.1.1 相同（本版仅验证发版脚本链路）
- 版本 0.1.2 / build 3

## v0.1.1（2026-12-21 仓库更名 + review 修复）
- GitHub 仓库更名：`zlizpro/yanque` → `zlizpro/eaves-sparrow`（英文名 Eaves Sparrow，GitHub 风格 kebab-case）
- Sparkle feed 地址同步：`https://zlizpro.github.io/eaves-sparrow/appcast.xml`（Info.plist SUFeedURL）
- 包含 2026-12-21 代码 review 全部修复（见下）；版本 0.1.1 / build 2
- 说明：v0.1.0 内部写死的旧 feed 地址（zlizpro.github.io/yanque/…）随仓库更名失效，v0.1.0 用户需手动升级到 0.1.1

## 2026-12-21 代码 review 修复
- 剪贴板隐私：`ClipboardMonitor.capture` 跳过 ConcealedType / TransientType / AutoGeneratedType 与主流密码管理器类型（实测：ConcealedType 复制不进历史，普通文本照常进）
- 记事同步移出主线程：`QuickNoteStore` AppleScript 在后台 Task 执行（`nonisolated static runAppleScriptSync`），完成后回主线程写 synced/lastError
- 收件箱下载流式化：`HTTPResponse.bodyFile` + `HTTPServer.writeResponse` 256KB 分块 FileHandle 流式发送；`Router.handleInboxDownload` 不再 `Data(contentsOf:)` 整文件入内存（实测 3MB 下载字节/哈希一致）
- 局域网防护：`HTTPServer` 请求体上限 2GB（413）；`/cast-forward` 只接受本机（403）；`/api/message` 限速 5 条/10 秒（429，实测第 6 条起 429）
- 待办英文时间解析：`parseDue` 支持 today / tomorrow / tonight / the day after tomorrow [at H:MM [am|pm]]（实测 Review PR tomorrow 9am → due 次日 09:00）
- 音频标签备份：每源文件只保留最近一份 `<name>.<ext>.bak`（先检查扩展名支持再备份）；设置→歌词 加「打开备份文件夹」
- 权限中心「一键开启」：不再每次都跳系统设置（只在可弹框项被拒/辅助功能未授权时跳）
- 低优先：桌面歌词 TimelineView 无内容时暂停；歌词磁盘缓存 500 条 LRU 裁剪；剪贴板上限调小即时裁剪；ID3 unsynchronised tag 拒绝改写（不损坏文件）；快捷输入小窗聚焦重试 4 次且已聚焦/失焦即停；`sparkle_appcast.py` 转义 `]]>`；`L.t()` 改为优先跟随主 App 语言设置

## v0.1.0（2026-12-21 首个公开版）
- 发布到 GitHub：`zlizpro/eaves-sparrow`（公开仓库，GPL-3.0 衍生）；Release `v0.1.0` 附 `EavesSparrow-0.1.0.zip`（Release 构建，ad-hoc 签名，未公证 → 首次打开需右键「打开」或 `xattr -dr com.apple.quarantine`）
- Sparkle 更新 feed 上线：`https://zlizpro.github.io/eaves-sparrow/appcast.xml`（GitHub Pages，`.github/workflows/static.yml` 从 `updater/` 部署，Pages build_type=workflow）；EdDSA 签名（自有密钥对）
- 版本号：`MARKETING_VERSION 0.1.0` / `CURRENT_PROJECT_VERSION 1`（此前沿用上游 2.7.3/271）
- README 更新：功能清单补全（桌面歌词/歌词导出/剪贴板/待办/记事/投屏/互传/权限中心/手势/自动更新）、安装与常见问题、发布构建流程

## 2026-12-21 基线 + 檐雀化

### 品牌（Boring Notch → 檐雀/EavesSparrow）
- 产品名 / 显示名 / Bundle ID 全面替换：`EavesSparrow.app`，显示名「檐雀」，Bundle ID `com.zliz.eavesparrow`（XPC helper：`com.zliz.eavesparrow.EavesSparrowXPCHelper`，服务名同步）
- 目标 / 模块 / 目录 / 类名：`boringNotch`→`eavesparrow`，`BoringNotchXPCHelper`→`EavesSparrowXPCHelper`，`Boring*` 类 → `EavesSparrow*`
- 工程改名 `EavesSparrow.xcodeproj`（scheme：eavesparrow / EavesSparrowXPCHelper）
- UI 文案：欢迎页 / 权限引导 / 设置窗标题 / 菜单 → 檐雀；releaseName 代号 "檐雀 🐦"
- Sparkle 更新源切走：SUFeedURL → `https://zlizpro.github.io/eaves-sparrow/appcast.xml`（appcast 置空，自有更新历史从 0 开始；SUPublicEDKey 待 P3 发布时换自有 EdDSA 密钥对）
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

### 歌词数据层（D1，2026-12-21）
- Vendored **LyricsKit v0.11.3**（MPL-2.0）到 `Vendor/LyricsKit`（改动见 `Vendor/LyricsKit/PATCHES.md`：全局 `Regex(...)` → `try! Regex(...)`，适配 Swift 6 工具链；不改其他逻辑）
- provider 存活实测：**netease ✅ / qq ✅ / kugou ✅**（中文歌好）、**gecimi ❌ / syair ❌**（已停用不接）
- `managers/LyricsManager.swift`：多 provider 并行搜索（2.5s 窗口）→ 选歌优先 `isMatched()`（歌名+歌手匹配），否则 quality ≥ 0.65（NaN 记 0）→ 无结果走 **lrclib.net** 兜底（`/api/search`，取时长最接近的 syncedLyrics）→ LRC 解析（`Lyrics(_:)`）+ 内存缓存（100 条）
- DEBUG 探针：`EAVESSPARROW_LYRICS_PROBE="[lrclib:]歌名|歌手|时长秒"` 直接运行 App 可执行文件，打印解析行后退出
- 实测：晴天/周杰伦→kugou 52 行；Shape of You/Ed Sheeran→netease 135 行；不存在的歌→NONE（不错配）；lrclib 路径→Tranquilize 51 行

### Stage 3.5 / F2 幕投融合 期 2（2026-12-21）
- **数据完全独立**：全局把 `Library/Application Support/MacastNext` 改为 `Library/Application Support/EavesSparrow/Cast`（21 处：AudioCache / CastService workDir / AppModel messages / LibMPVEngine watch_later / LivePlaylist / PhotoCache / NVADanmaku / UserScripts / WebAdmin / AirPlayService）
- 关闭幕投仓库自动更新检查：`autoCheckUpdate` 默认 false
- **CLI 无头**：`--cli`/`--headless` → `CLIRunner.run()`；`--version` 打印 檐雀 版本
- **Google Cast 打包**：`Vendor/CastResources/bin/cast-receiver`（17M）+ pbxproj 新增 Run Script 阶段「Copy Cast resources」（→ `Contents/Resources/bin/cast-receiver`，如 `Vendor/CastResources/Frameworks` 有 dylib 也拷 Frameworks）；`ENABLE_USER_SCRIPT_SANDBOXING` YES→NO（脚本写 build 产物被沙盒拦）
- **NVA 哔哩必连**：已随服务层迁入（NVA manager started）；`nva_client.py --skip-bili` 35 过 / 10 败（失败多为 skip-bili 跳过真实播放、以及旧日志路径检查）
- **UxPlay 不做**（12-21 哥：系统已带隔空播放接收器）→ CastSettings 去掉 UxPlay 区块与 AirPlay(UxPlay) 开关，协议页脚注改为说明系统「隔空播放接收器」；拷贝来的 UxPlay.app 已删除
- 许可：THIRD-PARTY.md 加 zlizpro/MacastNext（GPL-3.0）与 libmpv/FFmpeg
- 实测：cast-receiver started pid→:8009 forward=/cast-forward；SSDP 1900、DLNA HTTP、LocalSend 53317（幕投未运行时）；libmpv 2.6
- **设置页补齐**（F2 收尾）：投屏设置页现有 投屏接收（开关/设备名/端口/地址/启动后自动接收）· 文件传送（LocalSend）· 协议（Google Cast/NVA）· 播放（播放器选择 内嵌MPV/外部mpv/IINA/浏览器、窗口大小 小/标准/大、窗口位置 5 档、默认音量滑块、图片轮播间隔、窗口置顶、硬解）· 直播频道 M3U8（频道点播 + TextEditor 编辑 + 保存）· 高级（HTTP 端口应用、打开配置文件夹、打开网页设置、打开消息窗口）；菜单栏菜单加「投屏接收」开关；新增 30 条 zh-Hans
- 未做：T1 扫码网页传 与 幕投 `/files` 网页上传合并；libmpv dylib 闭包打包进 app（dev 仍走 /opt/homebrew/lib）；照片/音频/直播/NVA 真机验证
### 2026-12-21 方案 A：刘海「投屏」tab（幕投界面进灵动岛）
- 新增 `eavesparrow/Cast/CastPanelView.swift`（640×146 横排）：状态行（状态点·设备名·正在接收投屏·地址·停止/开始投屏）→ 左「正在播放」卡片（标题 / 来源·状态 / 进度条+时间 或 照片 ◀上一张·下一张▶·轮播 + 计数 / 播放·暂停 + 停止；空闲时显示「等待投屏… 在手机投屏列表里选择 檐雀」）→ 右「快捷设置」列（接收协议 8 组合下拉 / 文件传送开关 / 播放器下拉 / 直播频道下拉 / 消息·发文件 打开窗口…）
- tab 栏第 6 个 tab `tv`「投屏」（NotchViews.cast；TabSelectionView tabs；ContentView switch）
- pbxproj：CastPanelView.swift 入 Cast group + Sources（FA70…1051/2051）
- 实测：AX 确认 6 tab + 投屏面板全部元素；DLNA 播放状态卡片显示「檐雀 / 来自 DLNA · 127.0.0.1 · 已暂停 / 0:00:05 / 0:00:30 / 播放·停止」；空闲态「等待投屏…」
- 调试注意：测试脚本 axdump 原 80 节点上限会被播放窗吃光 → 提到 600 节点；30s 测试片播完即 EOF，截图宜在 Pause 状态下截
- 反馈修正（哥 16:11）：投屏入口从 tab 栏移到**右上角齿轮左侧**常驻按钮（airplayvideo 胶囊，点击切 `currentView = .cast`，投屏中带绿点；tab 栏恢复 5 个）；原来的「投屏中 tv 胶囊（点击停止）」合并进它
- 反馈修正（哥 16:12）：投屏面板字号太小 → 全面放大：状态行 14/12pt、地址 11pt、卡片标题 15pt、副标题 12pt、时间 11pt、右列标签 13pt、提示 11pt；按钮 controlSize mini→small、picker/toggle small + 12pt；右列宽 300；面板内容实测到 y≈320/420 留有余量不裁切
- 反馈修正（哥 16:14，协议下拉截图）：8 个组合要滚动、且含已废弃的 AirPlay 选项（UxPlay 不做后选了会静默重置）→ 精简为 4 项：DLNA / DLNA + Cast / DLNA + NVA / DLNA + Cast + NVA（protocolSelection setter 只调 setCast/setNVA）；AX 实测菜单项正好 4 个
- 反馈修正（哥 16:17）：设置→投屏里的 LocalSend/文件传送项挪到 设置→**互传**：投屏页移除「文件传送」区块与「LocalSend 端口」行、说明改为纯投屏；互传页新增「LocalSend」区块（LocalSend 文件传送开关、LocalSend 端口 53317、地址、说明）。
- 反馈修正（哥 16:20）：① 刘海投屏面板去掉「文件传送」行，改在**文件架（收件箱 tab）右上角**加「文件快传」胶囊按钮（LocalSend 开关 + 绿点，紧邻「互传」二维码按钮）；② 投屏面板再放大：设备名 16pt、状态 13、地址 12、按钮 regular 13pt、卡片标题 17pt/副标题 13/times 12、标签 15pt、picker regular 13pt 宽 172、右列 326 宽、间距 4；实测内容止于 y≈320/420 不裁切
- 反馈修正（哥 16:21）：「消息 / 发文件」也从投屏面板挪到**文件架**右上角（消息胶囊 → MessageWindowController.shared.show()，带中文「消息」；徽标化的 help「消息 · 发文件」）；投屏面板快捷列只剩 接收协议 / 播放器 / 直播 三行
- 反馈修正（哥 16:23）：① 消息按钮「打不开」——窗口其实已创建（日志 messages window shown、窗口在屏），但檐雀是菜单栏配件 app 未激活、窗口留在其他 app 后面 → `MessageWindowController.show()` 加 `NSApp.activate(ignoringOtherApps: true)` + `orderFrontRegardless()`；真实鼠标点击验证：窗口出现在 Hermes 之上、檐雀成为 frontmost ✓；② 投屏面板第三次放大：设备名 18/状态 14/地址 13/按钮 14/标题 19/副标题 14/时间 13/标签 17/picker 14pt 宽 190/右列 344/间距 5/卡片 padding 14；内容止于 y≈280-300/420
- 反馈修正（哥 16:27）：消息窗口设备下拉显示「幕投(i MacBook Pro)」→ 那是**同一台 Mac 上仍在运行的幕投 App**（独立 LocalSend 实例、指纹不同没被自过滤）→ `AppModel` 的 `onDevicesChanged` 过滤掉 ip ∈ 本机网卡地址（getIPv4Interfaces(includeTunnels: true) + 127.0.0.1/::1）的对端；实测列表只剩另一台机器 幕投(Mac mini)@192.168.0.100

### 2026-12-21 幕投融入收尾（按顺序清掉）
- **A 品牌 + 死代码（98ab46a）**：WebAdmin 页面（/ 高级设置、/files 上传页）、通知文案、WebAdmin pluginInfo author、UPnP serverHeader（MacastNext/0.3→EavesSparrow/1.0）、LocalSend serverHeader、日志（MacastNext started→EavesSparrow cast started，保留 `started http=` 片段）全部改 檐雀/EavesSparrow；设置页协议 footer 去掉 UxPlay 说明。**删除 AirPlayService.swift**（含 pbxproj 引用）+ AirPlay 相关：AppModel airplayRunning/uxplay*/setAirPlay/startAirPlayIfNeeded/installUxPlay/AirPlay audio watch（UxPlay -md/-ca 轮询）/update check（autoCheckUpdate 调用、checkForUpdates、updateStatus 等）/AudioWindow 的 AirPlay 分支/SettingsStore.airplayEnabled；**删除 Migration.swift（LegacyMigration）**。坑：pbxproj 按 `Migration.swift` 子串删行会连 SandboxMigration.swift 一起删 → 恢复时注意它属于 helpers 组（不是 Cast 组）。
- **B 网页上传合并（b1dd1c5）**：投屏端口 `/files` 改返回 T1 扫码网页传的同一页面（TransferWebPage.html「檐雀 · 传到这台 Mac」）；Router 新增免 token 接口 `POST /api/upload`（→ FileInbox）、`GET /api/files`（收件箱当天文件 JSON，id=文件名）、`GET /api/download/<id>`、`GET /api/ping`；互传设置页新增「固定上传页（免扫码）」行（`http://<ip>:<castPort>/files` + 复制）。实测：upload 200 → 文件落 `EavesSparrow/Inbox/<date>/`、files 列出、download 取回一致。
- **C 设置补全（760bf9c）**：投屏设置页新增 强制独显（forceDedicatedGPU）/ 浏览器打开自动复制链接（webAutoCopy）/ 外部 mpv 路径（mpvPath）/ 网络接口 SSDP 区块（blockedInterfaces、additionalInterfaces，逗号分隔 + 应用）；AppModel 新增 `setInterfaceFilters(blocked:additional:)`。AX 实测新控件出现。
- **D libmpv 打包（03d7334）**：`Vendor/CastResources/Frameworks/` 放 50 个 dylib 闭包（取自幕投 app 已改好 @loader_path 的 Frameworks，63M）；RunScript 阶段拷到 `Contents/Frameworks` 并 `install_name_tool -change <原路径> @rpath/libmpv.2.dylib`（同时处理 Debug 的 `EavesSparrow.debug.dylib`）；rpath `@executable_path/../Frameworks` 已在 LD_RUNPATH_SEARCH_PATHS。验证：otool 显示 @rpath/libmpv.2.dylib；重启后 `libmpv initialized (client api 2.6)`；lsof 显示从 `.app/Contents/Frameworks/libmpv.2.dylib` 加载。
- 余下仅有真机验证项（Google Cast 真机投 / NVA 真机 / 照片·音频·直播真机 / LocalSend 手机→檐雀 / 网页 /files 浏览器看）+ Developer ID 签名/公证（要发版才做）
- 反馈（哥 16:35 验证通过）：文件架右上角三个胶囊顺序改为 **文件快传 · 互传 · 消息**（消息放互传后面）
- 反馈（哥 16:38）：投屏设置的播放器窗口设置没对齐幕投 → 窗口大小补全 5 档并带尺寸标注：小 (640×360) / 标准 (960×540) / 大 (1280×720) / 自动 (屏幕 90%) / 全屏（之前只有 small/standard/large 3 档，缺 auto 与 fullscreen）
- 反馈（哥 16:40）：取消音频投播的独立弹窗（灵动岛主页已显示）→ 删 `AudioWindow.swift`（pbxproj 同步），AppModel setAudioMode/endAudio 不再调 AudioWindowController；`CastHomePlayerView` 在 `audioMode` 时补上「上一首 / 下一首」按钮（audioPrevious/audioNextTrack + audioHasPrev/Next 禁用态）。实测 DLNA 投 mp3：audio mode → on、无弹窗（仅刘海窗+桌面歌词窗）、主页显示 音频/正在播放/来自 DLNA/进度/上一首·暂停·下一首·停止 ✓
- 反馈（哥 16:46）：开启日历后主页内容乱了（标题压到 ❤️ 上）→ 日历或摄像头显示时隐藏两端槽位（只留 ⏮ ⏸ ⏭），`slotAreaWidth` 改为按实际槽位动态计算（播放 40 / 音量 80 / 其余 30 + 6 间距），标题 Marquee 最小宽 120→60。实测开日历后 AX 按钮 = 后退/暂停/前进（3 个），标题不再重叠
- 反馈（哥 16:51）：去掉灵动岛主页歌词，改为竖排三段：**最上歌名+歌手 → 中间一行播放按钮（居中）→ 最下进度条+时间**；删 `NotchLyricsView.swift`（pbxproj 同步），歌词只在桌面逐行歌词窗显示；「日历/摄像头时隐藏两端槽位」改回仅日历+摄像头同时开才隐藏（新布局里按钮行独占整行，日历不再挤），设置里「启用歌词」toggle 从媒体页移除、歌词页改名 Enable lyrics/启用歌词（仍控制歌词抓取供桌面歌词窗）
- **F3 回归（2026-12-21 18:47）**：自动化检查全过 —— app 运行 ✓ / cast-receiver started + 8009 监听 ✓ / ⌘⇧I 开刘海 + tab 栏 ✓ / 文件架(文件快传) ✓ / 剪贴板(剪贴板历史) ✓ / 待办 ✓ / 记事 ✓ / 投屏面板(接收协议) ✓ / 主页(12月) ✓ / 设置窗口(700 宽) ✓ / pbcopy → Clipboard/items.json 捕获 ✓。Release 构建成功，`EavesSparrow.app` 109M（Frameworks 70M · Resources 20M 含 bin/cast-receiver 17M · MacOS 19M）
- **手势控制 Beta 完善：横向手势（2026-12-21 19:10）**：
  - `Constants.swift` 新增 `gestureTabSwitchEnabled`、`gestureMediaSwipeEnabled`（默认 true）
  - `ContentView.swift`：展开态左右两指滑 → 在 5 个 tab 间循环切换（主页/文件架/剪贴板/待办/笔记；在投屏面板时前进→主页、后退→笔记）；收起态左右两指滑 → 上一首/下一首（`musicManager.nextTrack/previousTrack`，空闲时不动作）；阈值 `max(40, gestureSensitivity*0.5)`，一次手势只触发一次（`horizontalFired`），带触感反馈
  - 设置→通用→手势控制：启用「用横向手势切换媒体」（原禁用占位）＋新增「用横向手势切换标签页」，页脚说明更新（zh 同步）
  - 实测（合成 pixel scrollWheel 事件 /tmp/scrollpost）：左滑 home→shelf→clipboard→todo→notes→home 循环 ✓，右滑反向 ✓；设置项显示 ✓
- - **设置重新梳理（2026-12-21 19:35）**：
  - 侧栏 17 项由平铺改为 6 组（Section）：无标题组[通用/外观/高级] · 刘海[HUDs/电池] · 内容[媒体/歌词/日历] · 工具[文件架/剪贴板/待办/笔记] · 连接[互传/投屏] · 系统[快捷方式/权限] + 关于；设置窗默认 700×600 → 700×780（17 项一屏放下，已验证最底部「关于」y=823 < 窗口 bottom 856）
  - 快捷方式页：原来只有 2 个录制器（切换刘海展开 / 触发速览）；补上已生效但没入口的 3 个：快速记事 ⌘⇧N、新建待办 ⌘⇧T、剪贴板历史 ⌘⇧V（新「快速新建」分区 + 说明），「Notch」分区收纳原两项
  - 歌词页：删掉已失效的「Lyrics font size（小/中/大）」（刘海歌词移除后无人读取 `lyricsFontSize`）；「Enable lyrics」改名「自动抓取歌词」并加 footer 说明其只供桌面歌词窗；「桌面歌词」超长一栏拆成「桌面歌词（行为：开关/字号/下一行/译文/偏移/悬停隐藏/录屏隐藏/重置位置）」+「桌面歌词外观（字体/颜色/描边/不透明度/背景胶囊）」
  - 关于页 typo 「unkown」→「unknown」；新增 12 条 zh 文案
  - 审计过没问题：电池页的 Download indicators 整段本就注释掉（非死 UI）；文件架 Extensions 同样注释掉；HUD/日历页的权限提示保留（局部提示更直接，与权限中心不冲突）
：替换 SettingsPlaceholder →
  - `ClipboardSettings`：记录开关 / 捕获图片 / 捕获文件（`clipboardCaptureEnabled/Images/Files`）、历史上限 Picker 50/100/200/500（`clipboardMaxItems`，ClipboardMonitor.maxItems 读它）、已存条目数、清空历史（保留置顶）、打开存储文件夹（`storageFolderURL`）
  - `TodoSettings`：提醒事项权限状态胶囊 + 允许/去设置、默认提醒 Picker（`todoDefaultReminder`：不提醒/今天18:00/明天9:00/明天18:00 → QuickInputView 预选）、显示已完成开关（`todoShowCompleted` → TodoViews 过滤）、已加载数、立即刷新、打开提醒事项
  - `NotesSettings`：同步到备忘录开关（`notesSyncToNotesApp` → QuickNoteStore.add/retryUnsynced 尊重它，NotesView 显示「仅本地保存」+ internaldrive 图标）、备忘录文件夹名（`notesFolderName` → AppleScript 用该文件夹）、未同步计数+重试、已存记事数、打开备忘录、打开本地存储
  - 新增 44 条 zh-Hans 文案
  - 实测：设置窗侧栏 剪贴板 / 待办 / 笔记 三页 AX 全部控件命中 ✓
- - **歌词导出 A：旁挂 .lrc（2026-12-21 19:20）**：新增 `eavesparrow/managers/LyricsExport.swift`（LyricsExporter）+ `AudioTagWriter.swift`（pbxproj 已加）。
  - 文本 = `Lyrics.description`（idTags + `[tr]` 译文附件行，可被 LyricsKit 原样读回）
  - 入口：桌面歌词窗右键菜单（保存歌词为 .lrc… / 保存到本地歌词文件夹 / 写入音乐文件）、菜单栏「歌词」子菜单、设置→歌词→Export lyrics（自动保存开关 + 保存按钮）
  - 自动保存：`lyricsAutoSaveToLocalFolder`（默认关）→ finish() 拿到歌词后静默写入本地 LRC 文件夹（同名已存在不覆盖）
  - 实测：in-app 书签 + autoSave → `/private/tmp/eavesparrow_lrc/Lemon - 米津玄師.lrc` 4340 字节（含 `[00:00.851][tr]如果…` 译文行、[ti]/[ar] 等 idTags ✓）
- **歌词导出 B：写入音频文件标签（2026-12-21 19:20）**：`AudioTagWriter.embedLyrics`（纯 Foundation）MP3=ID3v2.4 USLT(UTF-8)、M4A/MP4=moov.udta.meta.ilst.©lyr、FLAC=VORBIS_COMMENT LYRICS=；先备份到 `~/Library/Application Support/EavesSparrow/Backups/<name>-<ts>.<ext>.bak`；当前曲目 = Music.app AppleScript `location of current track`（仅本地文件），拿不到则弹 NSOpenPanel 选 mp3/m4a/flac。实测（ffmpeg 生成的 3 种格式 + v2.3 mp3）：ffprobe 均读出歌词原文、title/artist 保留、`ffmpeg -f null -` 解码无错、时长不变；重复写入只替换不叠加 ✓
- - **设置 → 权限中心 + 一键开启（2026-12-21 19:05）**：新增 `eavesparrow/managers/PermissionsCenter.swift`（pbxproj 四件套）；侧栏「权限」（lock.shield）→ 7 项状态列表（相机/日历/提醒事项/通知/本地网络/自动化/辅助功能）+ 状态胶囊 + 逐项按钮；顶部「一键开启」：
  - 可弹框的（相机/日历/提醒/通知）依次 `requestAccess`/`requestFullAccess*`/`requestAuthorization`，仅对 notDetermined 触发；辅助功能走 XPCHelperClient 系统引导+跳设置；本地网络/自动化用 `x-apple.systempreferences:…?Privacy_LocalNetwork/Privacy_Automation` 深链
  - 实测：页面 7 项渲染正确（UI 为中文；相机未授权/日历+提醒+通知+辅助功能已授权/本地网络+自动化「系统按需询问」）；点「一键开启」弹出系统相机授权框（410×326 UserNotificationCenter 窗）✓；测试点了「不允许」→ 相机变已拒绝（已 `tccutil reset Camera com.zliz.eavesparrow`，但状态仍显示已拒绝，需系统设置里手开）
- - **歌词三项（LyricsX 差距补齐）**：
  - 歌词偏移：`Defaults.lyricsOffsetMs`（±5000ms，步进 50），桌面歌词渲染 elapsed 加 offset；设置→歌词 Stepper + 重置
  - 翻译/双语行：`line.attachments.translation()`（LyricsKit 已带，NetEase/QQ/Kugou 解析），设置 Toggle「Show translation line」，桌面歌词当前行下方小一号显示译文
  - 桌面歌词外观：字体族 Picker（System/Rounded/Serif/Monospaced/Kaiti）、ColorPicker 文字色（hex 存 Defaults；自定义色优先于专辑取色）、描边开关（4 向 1px 黑阴影）、不透明度滑块（0.3–1.0）、背景胶囊开关；窗口 collectionBehavior 加 `.fullScreenAuxiliary`（全屏 App 也能显示），窗口高 110→150
  - 实测（DEMO 播放 Lemon/米津玄師，netease）：`[lyrics] loaded source=netease lines=46 withTranslation=42`；桌面歌词窗截图 3 条文字带（当前行/翻译/下一行），自定义色 #FFD54A 生效（max rgb 241,208,97）
- **Sparkle appcast 脚手架**：
  - 生成檐雀自有 EdDSA 密钥对（Sparkle `generate_keys`）→ 公钥 `v/3UwrSomZ6tNh1oxpwf4zN/QEVNCHF0sqTNlM4iBGU=` 写入 `eavesparrow/Info.plist` SUPublicEDKey（替换掉 Boring Notch 的旧 key）；私钥存登录钥匙串 + 备份 `~/.config/eavesparrow/sparkle_private_key`（600）
  - `Scripts/sparkle_appcast.py`：调用 Sparkle `sign_update` 生成 edSignature/length，把 `<item>` 插入 `updater/appcast.xml`（同版本可重发），支持 `--dry-run` / `--key-file` / `--notes-url`
  - 实测：测试 zip 签名 → 写入 appcast → `sign_update --verify` 通过；无 key 文件时走钥匙串同样签名成功
  - 发布步骤（待发版）：Release 构建 → 打 zip → GitHub Release 上传 → 跑脚本生成 appcast item → 把 updater/appcast.xml 发布到 https://zlizpro.github.io/eaves-sparrow/appcast.xml（GitHub Pages）
- **幕投品牌残留清理（F2 收尾）**：`Descriptions.swift` DLNA/UPnP 设备描述 manufacturer/modelName/modelDescription 由 "Macast Next" 改为 `AppIdentity.name`（檐雀 / Eaves Sparrow；NVA 哔哩分支保持 Bilibili 品牌不动）；清理 Cast 目录下过时注释（Localization/FileInbox/LocalSendService/Router/MessageWindow/CastSettingsView）。实测 SSDP M-SEARCH → description.xml：friendlyName=檐雀(i MacBook Pro) / manufacturer=檐雀 / modelName=檐雀 / modelDescription=檐雀 DLNA MediaRenderer ✓
- 反馈（哥 17:24）：待办小窗带提醒设置 + 待办/记事都提供快捷键 →
  - 待办小窗（460×210）：提醒行 chips「不提醒 / 今天 18:00 / 明天 9:00 / 明天 18:00 / 自定义…（DatePicker 日期+时间）」，保存时作为 `due` 传给 `TodoManager.add(_:due:)`（explicitDue 有值时不再解析标题里的时间；无则照旧 parseDue）
  - 快捷键：记事 **⌘⇧N**（已有，直接弹记事小窗）、新增待办 **⌘⇧T**（`ShortcutConstants.quickTodo` → 弹待办小窗）；`QuickInputWindowController.show(kind:onSubmit:)` 回调签名改为 `(String, Date?) -> Void`
  - 实测（自动化点击输入框后）：⌘⇧T → 窗口 460×210 → 输入「小窗提醒测试」→ 点 chip「明天 9:00」→ 保存 → `[todo] added title=小窗提醒测试 due=2026-12-22 01:00 UTC`（明天 9:00 CST）✓ 窗口自动关；⌘⇧N → 460×138 记事窗 ✓
  - 备注：此环境下「小窗弹出即自动聚焦输入」不稳定（键盘事件到达 App/window/firstResponder 均正确但文字不进入），点一下输入框后输入/回车/Esc 全部正常 —— 真实使用若未自动聚焦请点一下输入框
- 反馈（哥 17:18）：新建待办/记事改为弹出小窗口输入 → 新增 `eavesparrow/managers/QuickInputWindow.swift`（pbxproj FA90…1007）：`QuickInputWindowController.shared.show(kind:.todo/.note, onSubmit:)` 在刘海下方居中弹 440×138 浮动小窗（borderless nonactivating panel，深色圆角卡片、图标+标题、TextField、保存/取消按钮、回车保存 Esc 取消、可拖动）；自动聚焦：`panel.makeFirstResponder(NSTextField)`（SwiftUI FocusState 在这个面板里不接键盘，且 SwiftUI 后续会抢回焦点 → 以 0.1s 间隔重试 ~0.8s，判 success 看 firstResponder 是 tf 的 field editor）；`TodoView`/`NotesView` 的行内输入框 → 「＋ 新建待办… / 写一条记事…」按钮弹窗；⌘⇧N 直接弹记事小窗。实测：点新建待办→弹窗→直接打字→回车 `[todo] added title=浮窗待办测试 due=2026-12-22 01:00 UTC` ✓ 窗口自动关；⌘⇧N→弹记事窗→打字→回车 `[notes] added synced=1` ✓；Esc 取消关闭 ✓（截图 quick_note.jpg）
- 反馈（哥 17:16）：新建待办/新建记事输入框没法用 → 根因：刘海窗口（`EavesSparrowSkyLightWindow` / `EavesSparrowWindow`）`canBecomeKey = false`，非 key 窗口里 SwiftUI TextField 拿不到键盘焦点。改 `canBecomeKey = true`。实测：点击 TextField → AX focused=true，CGEvent 输入文字进入；回车 → 待办 `[todo] added title=测试新建待办 due=2026-12-22 01:00 UTC` ✓、记事 `[notes] added synced=1` ✓，输入框清空（测试数据已清）
- 反馈（哥 17:14）：保留原版主页布局，只美化红框（待机封面）→ 撤销 `MusicIdleView`（删结构、mainContent 恢复总是 `MusicPlayerView`）；改为 `AlbumArtView` 内 `isIdle` 时用 `idleArtwork`（深灰渐变圆角方块 + music.note 音符，30pt 白 0.42，无 App 图标角标、无暗化遮罩、scale 1）替换 `defaultmusic` 心形封面；其余（歌名/歌手/5 槽按钮/进度条）保持原样。实测（音乐 paused/idle）：窗口截图左侧 180×180px 区域为 60→40 渐变 + 音符亮像素 ✓
- 反馈（哥 17:12）：待机状态点「打开音乐」没反应 → `MusicManager.openMusicApp()` 原本 `guard let bundleID = bundleIdentifier else { return }`，而待机时 `bundleIdentifier` 是**空字符串**（非 nil）→ 查找 "" 的 App 失败直接返回。改为 nil/空串都回退 `com.apple.Music`，OpenConfiguration.activates = true，NSLog `[music] openMusicApp/Launched…`。实测：点击后 NSLog Launched com.apple.Music，窗口 z 序 音乐 出现在 访达/Hermes 之上 ✓
- 反馈（哥 17:09）：灵动岛展开时没有紧贴屏幕边缘（顶部有空隙）→ 根因：`ContentView` 里 `mainLayout.frame(height: open ? notchSize.height : nil)` 用了默认 `.center` 对齐，内部内容高约 168pt < 190pt，上下各空 ~11pt（像素测量：黑色形状从 y≈11pt 开始，顶部 11pt 透明）。改 `.frame(height: ..., alignment: .top)`。实测：刘海窗 bounds (436,0,640,210)，黑形 opaque 从 y=0 开始 ✓ 像素级验证
- 反馈（哥 17:08）：没播放时红框里（默认心形专辑图 + 灰控制条 0:00/0:00）太丑 → 新增 `MusicIdleView`：`NotchHomeView.mainContent` 在 `castModel.nowPlaying == nil && musicManager.isPlayerIdle` 时显示空态卡——深灰渐变圆角方块(86×86)+音符图标、标题「未在播放」、副标题「在音乐 App 里放首歌，或用手机投屏」、两个胶囊按钮「打开音乐」(openMusicApp) /「投屏」(切到投屏面板)；不再渲染 5 个灰槽位按钮和 0:00 进度条。实测 stopped 状态 AX：「未在播放」+ 两按钮可点 ✓ 截图 home_idle.jpg
- 反馈（哥 17:06）：投屏/设置按钮没有悬停提示 + 字大一点 → 抽成共用 `HoverTipModifier` + `.hoverTip(_:fontSize:alignTrailing:)`（TabButton.swift）；字号 9.5→**12pt**、胶囊底色更实(白0.12黑底0.95白描边)带阴影、offset = fontSize+9；TabButton 改用 `.hoverTip(label)`；`EavesSparrowHeader` 的投屏/设置按钮加 `.hoverTip(L.t("投屏","Cast")/L.t("设置","Settings"), alignTrailing: true)`（靠右边缘 trailing 对齐，提示不超出窗口）；设置按钮 `.help` 本地化。实测 diff 截图：悬停投屏/设置按钮正下方均出现提示（x… y 65..110px）✓
- 反馈（哥 17:04）：灵动岛 tab 鼠标经过时显示文字提醒 → `TabButton` 加 `@State hovering` + `.onHover`，悬停时在 tab 下方浮出小胶囊文字标签（9.5pt 白字 + 黑 0.82 底 + 细白描边，offset y 16，allowsHitTesting(false)，0.12s 淡入）；`tabs` 标签本地化 L.t：主页/文件架/剪贴板/待办/笔记；去掉 `TabSelectionView` 的 `.clipShape(Capsule())` 否则浮出标签会被裁掉；保留 `.help`。实测（diff 截图）：鼠标移到待办 tab，其正下方 y≈24pt 出现新渲染区域 ✓
- **Stage 4 / C2 增强：编辑已有待办的提醒时间**：`TodoManager.setDue(_:due:)`（写 dueDateComponents + EKAlarm，nil=清除提醒并清空 alarms）；`TodoView` 行内加 🕐 时钟按钮（无提醒显示 clock 灰色，有提醒显示 clock.badge.checkmark 强调色）→ popover：DatePicker(date+hourAndMinute) + 清除 / 取消 / 确定（⌘↩）；默认值 = 下一个整点（已过 21 点→明天 9:00）。实测：press clock → popper 显示「提醒时间/清除/取消/确定」→ 确定 setDue 写回 ✓；清除 setDue due=nil ✓（测试提醒已删）
- **Stage 4 / C1 剪贴板增强**：`ClipboardItem.pinned`；`ClipboardMonitor.displayItems`（置顶在前）；`togglePin`；上限裁剪/清空只动非置顶；`ClipboardView` 加搜索框（按 snippet 过滤，无匹配提示）+ 行内 📌 置顶按钮（黄色 pin.fill）；新增全局快捷键 **⌘⇧V**（ShortcutConstants.clipboardHistory → 打开刘海并切到剪贴板 tab）。实测 ⌘⇧V 直接打开剪贴板、pbcopy 文本入列、AX 显示「剪贴板历史 1 剪贴板搜索测试 alpha 17:01」+ 截图 clip_v2.jpg
- 反馈（哥 16:59）：主页日程区显示待办 + 读取系统待办 → `CalendarView` 监听 `TodoManager.shared`：今天显示「未完成 + 无日期或已到期/逾期」的待办，其它日期显示到期日=那天的待办；`EventListView` 加 `todos` 参数在日程 List 末尾渲染待办行（○ 圆圈点击完成 → todo.toggle 写回 Reminders；标题；右侧 HH:mm/明天/M/d/「待办」）；无日程但有待办时不再显示「今天无日程」占位；onAppear 时 reload TodoManager。实测主页 AX 出现 MiniCRM/售后聚合功能/报价聚合功能 等待办行 + 截图 home_todo_agenda.jpg
- 反馈（哥 16:55）：待办要有提醒功能 + 记事同步系统应用 →
  - **待办提醒**：`TodoManager.parseDue(from:)` 解析输入里的时间（今天/明天/后天/大后天 [HH:mm]、M/d 或 M月d日 [HH:mm]、纯 HH:mm），`add()` 写入 `dueDateComponents` + `EKAlarm(absoluteDate:)` 系统通知提醒；已实测 `待办提醒测试 明天 9:00` → Reminders 显示 2026-12-22 09:00 ✓（osascript 核对）
  - **Stage 4 / C3 快速记事**（新文件 `eavesparrow/managers/QuickNoteStore.swift` + `NotesViews.swift`，pbxproj FA90…1005/1006）：记事存本地 `…/EavesSparrow/Notes/notes.json`，每条通过 NSAppleScript 同步写入系统**备忘录** App 文件夹「檐雀」（时间+正文，需自动化授权；失败可「重试」）；`NotesView` 替换「笔记」tab（标题+计数+同步状态、输入回车保存、行内 ✓同步/⚠、✕）；全局快捷键 ⌘⇧N 打开刘海并切到笔记 tab；pbxproj NSAppleEventsUsageDescription 文案提到 Notes；自测钩子 `EAVESSPARROW_TODO_TEST` / `EAVESSPARROW_NOTE_TEST`。实测：`[notes] added synced=1`，osascript 核对 Notes「檐雀」夹里有该条 ✓（测试数据已清）
- **Stage 4 / C2 待办（EventKit Reminders）**（新文件 `eavesparrow/managers/TodoManager.swift` + `TodoViews.swift`，pbxproj FA90…1003/1004）：`TodoManager.shared`（EKEventStore：全部 reminders 排序 未完成优先→到期→优先级；toggle 勾选完成写回；add 快速添加进默认 Reminders 列表；delete 删除；.EKEventStoreChanged 自动刷新；首次进 tab requestAccessIfNeeded）；`TodoView` 替换刘海「待办」tab 占位：标题行(待办+未完成计数) + 快速添加输入框(回车添加) + 列表行(圆圈勾选/删除/标题/到期日 今天HH:mm·明天·昨天·超期橙色)；无权限时引导授权/打开系统设置。实测：读取到系统真实提醒（8 条未完成），AX 显示正常；截图 todo_tab.jpg
- **Stage 4 / C1 剪贴板 MVP**（新文件 `eavesparrow/managers/ClipboardMonitor.swift` + `ClipboardViews.swift`，pbxproj FA90…）：`ClipboardMonitor.shared` 0.4s 轮询 `NSPasteboard.changeCount` → 捕获 文件URL / 图片(PNG存 images/<uuid>.png) / 文本，JSON 存 `~/Library/Application Support/EavesSparrow/Clipboard/items.json`，上限 200 条、去重上移、self-write 忽略；`ClipboardView` 替换刘海「剪贴板」tab 占位：标题行(图标+剪贴板历史+计数+清空) + 列表(20×20 缩略图/图标 · snippet · HH:mm · ✕)，点条目写回剪贴板；AppDelegate 启动 `ClipboardMonitor.shared.start()`。实测 pbcopy → items.json 有记录 → 剪贴板 tab AX 显示「剪贴板历史」「檐雀剪贴板测试 12345」+ 截图正常

### Stage 3.5 / F1 幕投融合 期 1（2026-12-21）
- **去沙盒**：`eavesparrow.entitlements` 删除 `com.apple.security.app-sandbox`，加 `com.apple.security.cs.disable-library-validation`（加载 Homebrew libmpv）
- `helpers/SandboxMigration.swift`：首次启动把容器偏好 plist（全量覆盖，15 key）与 `Application Support/eavesparrow`（搁架/歌词缓存/收件箱）拷到非容器路径；DEBUG env `EAVESSPARROW_FORCE_MIGRATE` 强制重跑；实测迁移后 `lyricsDesktopEnabled`/`menubarIcon`/`appLanguage` 都在
  - 坑：容器还在时 `defaults` CLI 仍读写容器 plist → 验证要看 `~/Library/Preferences/com.zliz.eavesparrow.plist`（plutil/PlistBuddy）
- **vendor 幕投服务层** 37 文件 → `eavesparrow/Cast/`（排除 `MacastNextApp`/`main`/`MenuBarView`/`SettingsView`/`SettingsWindow`/`StatusBarController`）；`AppModel` 屏蔽 StatusBarController 引用；`AppIdentity` → 檐雀 / Eaves Sparrow；默认设备名 檐雀(host)；数据目录改 `~/Library/Application Support/EavesSparrow/Cast`（幕投独立，不共用）；日志 `~/Library/Logs/EavesSparrowCast.log`；`localSendEnabled` 默认 true
- pbxproj：新 PBXGroup `Cast` + 38 fileRefs/buildFiles（FA70…）；`OTHER_LDFLAGS = -L/opt/homebrew/lib -lmpv`、`SWIFT_INCLUDE_PATHS = Vendor/CLibMPV`、rpath `/opt/homebrew/lib`
- 接入：`applicationDidFinishLaunching` → `AppModel.shared.startIfNeeded()`；`applicationWillTerminate` → `stopSync()`
- `FileInbox` → `~/Library/Application Support/EavesSparrow/Inbox/<date>/`（与 T1 扫码网页传共用）；`AppModel.receiveFile` → 自动进搁架（Bookmark → ShelfStateViewModel.add）
- UI：设置侧栏新增「投屏」页 `CastSettings`（投屏接收开关 / 设备名+重命名 / DLNA 端口 / LocalSend 端口 / 地址 / LocalSend 开关 / Google Cast · NVA · AirPlay 开关）；刘海顶栏投屏中 tv 胶囊（点击停止）；`TransferSettings`/`CastSettings` 加 navigationTitle
- 实测：
  - 启动日志：SSDP 1900 加入 239.255.255.250；libmpv initialized (api 2.6)；DLNA http=61497；LocalSend port=53318（53317 被独立幕投占用时自动 +1）
  - DLNA：`MacastSwift/Scripts/sim_client.py` **31 项全 PASS**；libmpv 加载 test.mp4 (640×360) → 播放窗 640×392 出现；顶栏 tv 胶囊出现（截图）
  - LocalSend：python 模拟 prepare-upload → upload 200 → Inbox/localsend_test.txt 内容一致 → 搁架 +1（测试条目已清理）
  - 设置→投屏 中文正常

### Stage 3 / T1 扫码网页传 MVP（2026-12-21）
- `managers/TransferServer.swift`：NWListener TCP/HTTP 服务（ephemeral 端口）。路由：`GET /?t=`（手机页）、`POST /api/upload?t=&name=`（原始 body 流式写盘、512K 块、进度回调）、`GET /api/files`（搁架文件 JSON）、`GET /api/download/<id>`（流式下发，UTF-8 Content-Disposition）、`/api/ping`、`/api/cancel`。token 错一律 403；>2GB → 413；文件名净化 + 重名 `(1)`
- `managers/TransferWebPage.swift`：单文件内嵌 HTML（无外链、离线可用）：多选上传 + XHR 进度条 + 已传列表 + Mac 文件列表（5s 刷新）下载；token 从 `?t=` 读
- `managers/TransferSession.swift`：token（128-bit hex）、15 分钟无活动自动关（30s 轮询）、LAN IPv4 探测（跳过 utun/awdl/198.18 等）、uploads 进度、收到文件 → Bookmark → `ShelfStateViewModel.add`
- `managers/TransferViews.swift`：`TransferQR`（CIFilter.qrCodeGenerator + 整数倍放大）、`TransferQRCodeView`、`TransferPanelView`（刘海面板：104pt 二维码 + 短地址 + 进度 + Stop）、`TransferSettings`（设置→互传：开关 + 190pt 二维码 + 复制链接 / 换一个链接 + 进度）
- 接入：ShelfView 收件箱面板右上「互传」按钮（qrcode 图标+文字），激活时面板切换为互传面板；Settings 侧栏 Transfer 占位页 → `TransferSettings()`
- 落盘：`Application Support/EavesSparrow/Inbox/yyyy-MM-dd/<name>`（沙盒容器内）
- DEBUG 探针 `EAVESSPARROW_TRANSFER_PROBE=1`：起会话打印 `TRANSFER_URL`，60s 后打印 `TRANSFER_RECEIVED`
- 实测（python 模拟手机）：页面 200；坏 token 403；上传 200 → 出现在 `/api/files`（搁架写入）→ 下载 50B 完全一致；LAN IP（192.168.0.114）路径同样 200；UI：收件箱出现 测试文件.txt + 互传按钮；按互传 → 二维码被 Vision 解码为 `http://192.168.0.114:60494/?t=…`；设置→互传页中文正常
- 真机验证（2026-12-21）：鸿蒙手机（同 Wi-Fi）扫码打开页面 → 选文件 → 传成功，搁架出现文件 ✓（验收通过）；进度显示目前只在刘海面板/设置页

### 桌面逐行歌词窗（复刻 LyricsX Karaoke 歌词窗，2026-12-21）
- 新文件 `managers/DesktopLyricsWindowController.swift`：无边框透明悬浮窗（.floating / canJoinAllSpaces），600×110 窗口内居中一个**贴合文字的黑色圆角胶囊**（radius = 字号/2，黑 62%）
- **当前行粗体 + 逐字/整行进度填充**：优先用 LRC timetag（`line.attachments.timetag.tags` 的 index/time 插值）；没有 timetag 就按「本行开始 → 下一行开始」线性填充；已唱部分用封面主色（playerColorTinting）或白色，未唱部分 45% 白
- 下一行小字（可关）；无歌词/未播放时整窗透明（不画空黑条）
- 交互：整窗可拖拽（isMovableByWindowBackground），移动后存屏幕比例 lyricsDesktopXFactor/YFactor；鼠标划过隐藏（onHover → opacity 0）；截屏隐藏（sharingType = .none）；「重置位置」按钮
- 设置→歌词→「桌面逐行歌词」区：开关、字号 18/24/30/36、显示下一行、鼠标划过时隐藏、在屏幕录制中隐藏、重置位置；菜单栏菜单加「桌面逐行歌词」开关
- Defaults：lyricsDesktopEnabled(false) / FontSize(24) / ShowNext(true) / MouseHide(true) / HideInScreenShot(true) / XFactor(0.5) / YFactor(0.16)
- 实测：demo 连续 4 帧亮列占比 0.52 → 0.64 → 0.98 → 换行 0.02（逐字填充推进）；胶囊 alpha bbox ≈193×77pt；设置页全中文
- 踩坑：窗口默认出现在屏幕下方居中，鼠标光标若恰在窗内 → onHover 立即触发隐藏、整窗透明（不是渲染问题）；screencapture 抓不到是 sharingType=.none 生效

### 主页默认槽位（2026-12-21）
- `MusicControlButton.defaultLayout`: 空/⏮/⏸/⏭/空 → **收藏 · 上一首 · 播放暂停 · 下一首 · 循环**（5 键 184pt 与槽位区宽一致）；仍可在 设置 → 媒体 → 媒体控制 的槽位面板拖拽改（shuffle / repeat / volume / favorite / ±15s）

### 主页布局重设计（2026-12-21）
- `MusicControlsView` 重构为单一 GeometryReader 三段式：**顶行** 歌名/歌手（左）+ 播放槽位按钮（右对齐，槽位区宽 184）→ **歌词三行** → **进度条（含时间）**
- 修复：播放按钮 ⏮⏸⏭ 原来压在进度条上（GeometryReader 溢出 + slotToolbar 居中）→ 槽位改到右上角；底部时间贴边被裁 → 压紧 padding（顶 4、VStack 间距 4、行高=字号+5）
- `NotchLyricsView` 上下边 6% 渐隐 mask；层次：当前行白色 semibold、上下行 38% 白

### 歌词体验（D3，2026-12-21）
- **新增设置页「歌词」**（设置侧栏 → 歌词）：启用开关、字号（小 11 / 中 13 / 大 15，视图 clamp 11…15）、来源开关（网易云 / QQ 音乐 / 酷狗音乐 / lrclib.net 兜底）、首选来源（自动 / 网易云 / QQ / 酷狗）、本地 LRC 目录选择（NSOpenPanel + security-scoped bookmark，可清除）、歌词缓存条数 + 清空按钮
- **磁盘缓存**：`Application Support/eavesparrow/Lyrics/<sha256>.lrcx`（LyricsKit `description` 写，`Lyrics(text)` 读），搜索链：内存缓存 → 本地 LRC → 磁盘缓存 → providers → lrclib
- **本地 LRC 目录**：搜索时在该目录找与歌名匹配（规整后精确/包含）的 `.lrc` / `.lrcx`（UTF-8 / UTF-16 / GB18030），命中即用（source=local）
- `NotchLyricsView` 字号接 `lyricsFontSize`（rowHeight = 字号 + 5）
- 新增 19 条 UI 文案的 zh-Hans 翻译
- 实测：缓存二次命中 source=cache；本地 LRC 命中 source=local 3 行；字号 15 布局正常（18 会挤压已去掉）
- 当前歌词行按封面主色取色（playerColorTinting 开启时用 musicManager.avgColor 提亮 0.85；其余行仍 38% 白）
- **手动搜索**（设置→歌词→手动搜索）：输入歌曲名/歌手 → 搜索 → 候选列表（title / artist / source · 行数，按 isMatched+quality 排序并按 title|artist|行数去重）→「使用」应用到当前歌曲并写入缓存
- DEBUG 探针  打印候选并 apply 第一个；demo 环境  注入青蓝 avgColor 验取色
- 未做（D3 剩余）：HUD 歌词窗

### 歌词同步视图（D2，2026-12-21）
- `components/Notch/NotchLyricsView.swift`：三行窗口同步歌词——当前行白色加粗、上下行 38% 白、二分查找当前行、TimelineView 0.25s 推进（`elapsedTime + timestampDate × playbackRate`）
- 主页 `songInfo` 旧的单行 Marquee 歌词块 → `NotchLyricsView`（`Defaults[.enableLyrics]` 控制）
- MusicManager：删掉旧歌词抓取（Apple Music AppleScript + 简易 lrclib），`fetchLyricsIfAvailable` 改转调 `LyricsManager.shared.search(title:artist:duration:)`（带 state.duration）；空曲目状态 reset
- `enableLyrics` 默认改 true（主打功能）
- DEBUG demo：`EAVESSPARROW_LYRICS_DEMO="歌名|歌手|时长"` 注入假播放态并自动打开刘海（截图验收用）
- 实测：晴天/周杰伦 → 0:32 高亮「故事的小黄花」→ 0:37 自动推进「童年的荡秋千」，三行窗口居中 ✓

## 2026-12-22 移除 GitHub Actions 自动发版
- 删除 `.github/workflows/release.yml`：macOS 托管 runner 排队太久（10~15 分钟，偶尔直接被判 not acquired 失败），发版统一走本机 `Scripts/release.sh`（已用自签证书签名）
- 同时清掉 repo secrets：`SIGNING_CERT_P12_BASE64` / `SIGNING_CERT_PASSWORD` / `SIGNING_CERT_PEM` / `SPARKLE_PRIVATE_KEY`

## 2026-12-24 v0.3.12
- 新增验证码提取插件（MessAuto Swift 复刻）：信息 / Mail / 通知中心三源 → CodeParser → 悬浮窗 / 剪贴板 / 自动粘贴 / 自动回车；设置→工具→验证码（总开关、投递、监听、识别规则、自检）；需完全磁盘访问 + 辅助功能
- 歌词对标 LyricsX：P1（菜单栏歌词+合并图标、歌词窗口、繁简转换、行过滤+标记错误、歌词快捷键+菜单偏移、暂停隐藏、拖放导入、点击穿透）与 P2（单行/竖排模式、进度色/描边色、精确搜索+优先双语、日文注音、酷我源+Gecimi/Syair 开关、跟随播放器启停、Touch Bar 歌词）
- 搜索歌词独立窗口（歌曲/艺人 + 歌曲·艺人·来源结果表 + 封面，自动带入当前歌，双击应用）；菜单栏 歌词 ▸ 搜索歌词…
- 歌词窗口改版：无标题栏圆角半透明浮窗（原版样式），当前行整行黄绿发光
- 桌面逐行歌词：同步进度填充 + 整行光晕；修单行/竖排模式下 next 置 nil 导致进度几乎不涨；注音改为仅在开启时生成；KeyableBorderlessWindow 修无边框窗菜单交互；搜索歌词窗重开刷新
- 版本 0.3.12 / build 48
