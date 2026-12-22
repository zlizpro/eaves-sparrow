# 贡献指南（檐雀 / EavesSparrow）

檐雀是 Boring Notch（GPL-3.0）的衍生作品。按 GPLv3 要求：

- 衍生代码继续以 **GPL-3.0** 发布；MPL-2.0 文件（LyricsKit 等）保留原许可头
- 保留原项目版权声明与 `THIRD_PARTY_LICENSES`；新依赖进 `THIRD-PARTY.md`

## 本地构建

```bash
git clone https://github.com/zlizpro/eaves-sparrow.git
cd eavesparrow
open EavesSparrow.xcodeproj   # ⌘R（scheme: eavesparrow）
```

## 提改动

1. 分支命名 `feature/xxx` 或 `fix/xxx`
2. PR 描述：改了什么、为什么、截图/录屏（UI 改动必须）
3. 不升版本号、不触发发布（发布由维护者决定）

## 报 Bug

- 清晰标题 + 复现步骤 + 期望/实际行为 + 系统版本与 App 版本
- 安全漏洞走 `SECURITY.md` 的私有通道
