#!/usr/bin/env python3
"""檐雀（EavesSparrow）改名对齐审计 — 验证「檐雀化」只改了品牌、没动功能。

用法：
    python3 Scripts/audit_rebrand_alignment.py [--base <commit>] [-v]

原理：
    以原版 Boring Notch 的最后一个提交为基准（默认 b7611bb），把每个重命名/修改
    的文件取出原内容，按檐雀化替换规则（RULES + EXTRA）归一化后，与当前 HEAD
    内容逐文件比对。归一化后一致 = 纯品牌替换；不一致则列出差异，只有进入
    KNOWN 白名单的才视为「已知有意修改」，其余一律判 FAIL（exit 1）。

何时用：
    - 再次批量改名 / 换品牌之后
    - 从上游 merge 新版本后检查是否混入意外改动
    - 发布前合规复查（残留品牌词、资产引用自洽）
"""
import argparse
import difflib
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# 替换规则（顺序敏感，与 eavesparrow_rebrand 批次一致：复合串 → 专用 → 通用）
RULES = [
    ("theboringteam.boringnotch.BoringNotchXPCHelper", "com.zliz.eavesparrow.EavesSparrowXPCHelper"),
    ("theboringteam.boringnotch", "com.zliz.eavesparrow"),
    ("theboringteam.boringNotch", "com.zliz.eavesparrow"),
    ('PRODUCT_NAME = "Boring Notch";', 'PRODUCT_NAME = "EavesSparrow";'),
    ('INFOPLIST_KEY_CFBundleDisplayName = "Boring Notch";', 'INFOPLIST_KEY_CFBundleDisplayName = "檐雀";'),
    ('INFOPLIST_KEY_CFBundleName = "Boring Notch";', 'INFOPLIST_KEY_CFBundleName = "EavesSparrow";'),
    ('path = "Boring Notch.app";', 'path = "EavesSparrow.app";'),
    ("/* Boring Notch.app */", "/* EavesSparrow.app */"),
    ('"Boring Notch Settings"', '"檐雀设置"'),
    ('"Restart Boring Notch"', '"重启檐雀"'),
    ("Boring Notch.app", "EavesSparrow.app"),
    ("VOLUME_NAME', 'Boring Notch'", "VOLUME_NAME', 'EavesSparrow'"),
    ("https://TheBoredTeam.github.io/boring.notch/appcast.xml", "https://zlizpro.github.io/eaves-sparrow/appcast.xml"),
    ('Image("theboringteam")', 'Image("eavesparrow")'),
    ("theboringteam.imageset", "eavesparrow.imageset"),
    ("TheBoringTeam.svg", "EavesSparrow.svg"),
    ("Flying Rabbit 🐇🪽", "檐雀 🐦"),
    ("Boring Notch", "檐雀"),
    ("The Boring Notch Team", "檐雀团队"),
    ("The Boring Team", "檐雀团队"),
    ("The Bored Team", "檐雀团队"),
    ("theboring.name", "github.com/zlizpro/eaves-sparrow"),
    ("boring.notch", "eavesparrow"),
    ("boringShelf", "eavesparrowShelf"),
    ("boring.m4a", "eavesparrow.m4a"),
    ("BoringNotchXPCHelper", "EavesSparrowXPCHelper"),
    ("BoringNotch", "EavesSparrow"),
    ("BoringViewCoordinator", "EavesSparrowViewCoordinator"),
    ("BoringCalendar", "EavesSparrowCalendar"),
    ("BoringHeader", "EavesSparrowHeader"),
    ("BoringBattery", "EavesSparrowBattery"),
    ("BoringViewModel", "EavesSparrowViewModel"),
    ("BoringExtrasMenu", "EavesSparrowExtrasMenu"),
    ("boringNotch", "eavesparrow"),
]
# 第二批遗留类名清理 + 有意的代码级修改
EXTRA = [
    ("BoringAnimations", "EavesSparrowAnimations"),
    ("BoringStatusMenu", "EavesSparrowStatusMenu"),
    ("BoringLargeButtons", "EavesSparrowLargeButtons"),
    ("BoringFaceAnimation", "EavesSparrowFaceAnimation"),
    ("Boring", "EavesSparrow"),
    # JSON key（无引号语境）：Restart Boring Notch → 重启檐雀
    ("Restart 檐雀", "重启檐雀"),
]
TEXT_EXT = (
    ".swift", ".pbxproj", ".xcstrings", ".plist", ".py", ".sh", ".md", ".xml",
    ".json", ".yml", ".yaml", ".metal", ".entitlements", ".xcconfig", ".txt",
    ".html", ".css", ".js",
)

# 已知有意差异（归一化后仍不同但经人工确认）：
#   文件 -> 原因
KNOWN = {
    "EavesSparrow/Assets.xcassets/logo2.imageset/Contents.json": "资产文件名配对（EavesSparrow icon.png 实际存在）",
    "EavesSparrow/Assets.xcassets/eavesparrow.imageset/Contents.json": "资产文件名配对（EavesSparrow.svg 实际存在）",
    "EavesSparrow/components/Notch/EavesSparrowExtrasMenu.swift": "GitHub 链接 → zlizpro/eaves-sparrow",
    "EavesSparrow/components/Settings/SettingsView.swift": "链接/署名/文案去 boring 双关",
    "EavesSparrow/EavesSparrowApp.swift": "欢迎音效 play(fileName: \"eavesparrow\")",
    "EavesSparrow/Localizable.xcstrings": "JSON 重排 + 删 2 个旧品牌键（语义校验通过）",
}
# xcstrings 里允许被删掉的旧品牌键
XCSTRING_KNOWN_REMOVED = {
    "Enable boring mirror",
    "Made with 🫶🏻 by not so boring not.people",
}
# 同路径修改（有意重写/补充，不进归一化对比）
MODIFIED_INTENTIONAL = {
    ".gitignore": "加 .xcodebuild-dd/",
    ".github/scripts/tests/test_extract_build_number.py": "品牌断言对齐",
    ".github/scripts/tests/test_workflow_smoke.py": "品牌断言对齐",
    "CONTRIBUTING.md": "重写为檐雀版",
    "README.md": "重写为檐雀版",
    "SECURITY.md": "重写为檐雀版",
    "Configuration/dmg/create_dmg.sh": "品牌文案",
    "Configuration/dmg/dmgbuild_settings.py": "DMG 卷名 EavesSparrow",
    "updater/appcast.xml": "清空为合法 Sparkle 空 feed",
}


def git(*args):
    r = subprocess.run(["git", "-C", str(ROOT)] + list(args), capture_output=True)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.decode(errors="replace"))
    return r.stdout


def norm(text):
    for pat, rep in RULES + EXTRA:
        text = text.replace(pat, rep)
    return text


def norm_obj(obj):
    """递归把规则应用到 JSON 的所有字符串值/键上"""
    if isinstance(obj, str):
        return norm(obj)
    if isinstance(obj, dict):
        return {norm(k): norm_obj(v) for k, v in obj.items()}
    if isinstance(obj, list):
        return [norm_obj(v) for v in obj]
    return obj


def audit_xcstrings(old_path, new_path, verbose):
    """xcstrings 语义对比：key 集合 + 同名 key 内容（规则归一化后）"""
    old = json.loads(git("show", f"{BASE_REF}:{old_path}"))
    new = json.load(open(ROOT / new_path, encoding="utf-8"))
    os_, ns_ = old.get("strings", {}), new.get("strings", {})
    # 旧 key 也过一遍归一化（Boring Notch→檐雀 这类改名才能对上）
    old_map = {norm(k): v for k, v in os_.items()}
    removed = sorted(set(old_map) - set(ns_))
    added = sorted(set(ns_) - set(old_map))
    changed = [k for k in old_map if k in ns_ and norm_obj(old_map[k]) != norm_obj(ns_[k])]
    problems = []
    for k in removed:
        if k not in XCSTRING_KNOWN_REMOVED:
            problems.append(f"xcstrings 意外删除 key: {k!r}")
    for k in changed:
        problems.append(f"xcstrings 同名 key 内容变化: {k!r}")
    if verbose or problems:
        print(f"  [xcstrings] keys {len(os_)}→{len(ns_)} | removed={removed} | added={added}")
        if changed:
            print(f"  [xcstrings] changed={changed[:10]}")
    # 残留品牌词（归一化对比看不到的部分：纯 'boring' 双关等）
    raw = json.dumps(ns_, ensure_ascii=False).lower()
    for w in ("boring", "theboredteam"):
        if w in raw:
            problems.append(f"xcstrings 残留 {w!r}")
    return problems


def main():
    global BASE_REF
    ap = argparse.ArgumentParser(description="檐雀改名对齐审计")
    ap.add_argument("--base", default="b7611bb", help="原版基准 commit（默认 Boring Notch 最后上游提交）")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args()
    BASE_REF = args.base

    try:
        git("rev-parse", "--verify", BASE_REF)
    except RuntimeError:
        sys.exit(f"✗ base commit 不存在: {BASE_REF}")

    ns = git("diff", "--name-status", "-M", BASE_REF, "HEAD").decode().splitlines()
    ren, mod, add, dele = [], [], [], []
    for line in ns:
        parts = line.split("\t")
        st = parts[0]
        if st.startswith("R"):
            ren.append((parts[1], parts[2]))
        elif st == "M":
            mod.append(parts[1])
        elif st == "A":
            add.append(parts[1])
        elif st == "D":
            dele.append(parts[1])

    print(f"基准 {BASE_REF} → HEAD：重命名 {len(ren)} | 同路径修改 {len(mod)} | 新增 {len(add)} | 删除 {len(dele)}")

    # 配对 D+A（被拆开的重命名，如 Localizable.xcstrings）
    pairs = list(ren)
    amap = {Path(p).name: p for p in add}
    for dp in list(dele):
        bn = Path(dp).name
        if bn in amap:
            pairs.append((dp, amap[bn]))
            dele.remove(dp)
            add.remove(amap.pop(bn))

    problems = []

    # —— 新增文件：只允许白名单 ——
    for p in add:
        if p not in ("CHANGELOG.md", "THIRD-PARTY.md"):
            problems.append(f"意外新增文件: {p}")
    if dele:
        problems.append(f"意外删除文件: {dele}")

    # —— 同路径修改：必须在有意清单里 ——
    for p in mod:
        if p not in MODIFIED_INTENTIONAL:
            problems.append(f"同路径修改未登记: {p}")

    # —— 重命名/配对文件：归一化逐文件对比 ——
    clean = 0
    known_hits = 0
    for old, new in pairs:
        if not old.endswith(TEXT_EXT):
            o = git("show", f"{BASE_REF}:{old}")
            n = (ROOT / new).read_bytes()
            if o != n:
                problems.append(f"二进制内容变化: {new}")
            else:
                clean += 1
            continue
        if new.endswith(".xcstrings"):
            problems += audit_xcstrings(old, new, args.verbose)
            clean += 1
            continue
        try:
            o = git("show", f"{BASE_REF}:{old}").decode("utf-8", errors="replace")
        except RuntimeError:
            o = ""
        n = (ROOT / new).read_text(encoding="utf-8", errors="replace")
        exp = norm(o)
        if exp == n:
            clean += 1
            continue
        if new in KNOWN:
            known_hits += 1
            if args.verbose:
                print(f"  [已知有意] {new}: {KNOWN[new]}")
            continue
        d = list(difflib.unified_diff(exp.splitlines(), n.splitlines(), lineterm="", n=1))
        problems.append(f"意外差异: {new}\n" + "\n".join("    " + x for x in d[:30]))

    # —— 全局：源码/资源残留旧品牌词（合规 URL 除外）——
    residual = []
    for base in ("eavesparrow", "EavesSparrowXPCHelper", "EavesSparrow.xcodeproj"):
        d = ROOT / base
        if not d.exists():
            continue
        files = [d] if d.is_file() else [
            f for f in d.rglob("*")
            if f.is_file() and f.suffix in (".swift", ".plist", ".metal", ".pbxproj", ".xcstrings", ".json", ".entitlements")
        ]
        for f in files:
            try:
                for i, line in enumerate(f.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
                    low = line.lower()
                    if "boring" in low and "github.com/theboredteam" not in low:
                        residual.append(f"{f.relative_to(ROOT)}:{i}: {line.strip()[:80]}")
            except OSError:
                pass
    if residual:
        problems.append(f"源码/资源残留旧品牌词 {len(residual)} 处:\n" + "\n".join("    " + r for r in residual[:20]))

    print(f"归一化一致: {clean}/{len(pairs)} 个重命名配对" + (f"（另有 {known_hits} 个已知有意差异）" if known_hits else ""))

    if problems:
        print(f"\n✗ 审计未通过，{len(problems)} 个问题：")
        for p in problems:
            print("  -", p)
        sys.exit(1)
    print("\n✓ 对齐审计通过：无意外差异，无旧品牌残留")


if __name__ == "__main__":
    main()
