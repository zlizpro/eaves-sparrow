#!/bin/bash
# 从上游 jseparator/CastPlus 最新 release tag 构建 Cast+ 插件（arm64+x86_64），更新 updater/plugins.json（不发布）。
# 用法: Scripts/update_castplus_upstream.sh [--force]
#   环境变量: MIN_APP=0.3.40  FORCE=1（跳过 Native*.swift 兼容检查，慎用）
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$HOME/dev/eavesparrow-release"
REPO="jseparator/CastPlus"
RELEASE_REPO="zlizpro/eaves-sparrow"
MIN_APP="${MIN_APP:-$(grep -m1 'MARKETING_VERSION' "$ROOT/EavesSparrow.xcodeproj/project.pbxproj" | sed 's/[^0-9.]//g')}"
[ -n "$MIN_APP" ] || MIN_APP="0.3.40"
FORCE="${FORCE:-0}"
[ "${1:-}" = "--force" ] && FORCE=1

command -v gh >/dev/null && command -v cargo >/dev/null || { echo "需要 gh 与 cargo" >&2; exit 1; }
LATEST=$(git ls-remote --tags --refs --sort=-v:refname "https://github.com/$REPO.git" 2>/dev/null \
  | awk '{print $2}' | sed 's#refs/tags/##' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
[ -n "$LATEST" ] || { echo "查询上游 tag 失败" >&2; exit 1; }
UPVER="${LATEST#v}"
CUR=$(env -u PYTHONPATH /usr/bin/python3 - "$ROOT/updater/plugins.json" <<'PY'
import json,sys
try: print(json.load(open(sys.argv[1])).get('castplus',{}).get('version',''))
except Exception: print('')
PY
)
if [ "$UPVER" = "$CUR" ] && [ "$FORCE" != "1" ]; then
  echo "castplus 已是最新上游版本 v${UPVER}（插件目录版本 ${CUR}）"
  exit 0
fi
echo "上游最新 ${LATEST}；当前目录版本 ${CUR:-无} → 构建 v${UPVER}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
curl -fsSL "https://codeload.github.com/$REPO/tar.gz/refs/tags/$LATEST" -o "$WORK/src.tar.gz"
tar -xzf "$WORK/src.tar.gz" -C "$WORK"
SRC="$(find "$WORK" -maxdepth 1 -type d -name 'CastPlus-*' | head -1)"
[ -d "$SRC/macos" ] || { echo "源码结构异常: $SRC" >&2; exit 1; }

# 上游原生播放器/事件协议兼容闸门：Native*.swift 变了通常意味着宿主里的副本要同步
GEN="$(cd "$SRC" && shasum -a 256 macos/NativeChannel.swift macos/NativeMedia.swift macos/NativeWindow.swift | awk '{print $1"  "$2}')"
BASE="$(cat "$ROOT/Scripts/castplus_upstream_native.sha256")"
if [ "$GEN" != "$BASE" ] && [ "$FORCE" != "1" ]; then
  echo "⚠️ 上游 $LATEST 的 macos/Native*.swift 已变化，可能含原生通道/事件协议变更：" >&2
  diff <(printf '%s\n' "$BASE") <(printf '%s\n' "$GEN") >&2 || true
  echo "请先把新 Native*.swift 同步进檐雀/幕投（保留 NSApp.activate 本地补丁），更新 Scripts/castplus_upstream_native.sha256 后再发插件；确需跳过可 FORCE=1。" >&2
  exit 2
fi

tc="$HOME/.rustup/toolchains/stable-aarch64-apple-darwin"
export PATH="$tc/bin:$PATH"
RUSTC="$tc/bin/rustc" "$tc/bin/cargo" build --release --manifest-path "$SRC/Cargo.toml" --target aarch64-apple-darwin -j 4 1>&2
RUSTC="$tc/bin/rustc" "$tc/bin/cargo" build --release --manifest-path "$SRC/Cargo.toml" --target x86_64-apple-darwin -j 4 1>&2

PKG="$WORK/pkg"; mkdir -p "$PKG"
lipo -create "$SRC/target/aarch64-apple-darwin/release/castplus-discovery" \
             "$SRC/target/x86_64-apple-darwin/release/castplus-discovery" \
             -output "$PKG/eaves-castplus"
chmod 755 "$PKG/eaves-castplus"
codesign --force -s - "$PKG/eaves-castplus" >/dev/null 2>&1 || true
cp "$SRC/LICENSE" "$PKG/LICENSE-CastPlus.txt"
env -u PYTHONPATH /usr/bin/python3 - "$PKG/manifest.json" "$UPVER" "$MIN_APP" <<'PY'
import json,sys
json.dump({"id":"castplus","name":"Cast+ (HarmonyOS projection)","version":sys.argv[2],"minAppVersion":sys.argv[3]},
          open(sys.argv[1],'w'),ensure_ascii=False,indent=2)
PY
mkdir -p "$OUT"
ZIP="$OUT/castplus-plugin-$UPVER.zip"
rm -f "$ZIP"
(cd "$PKG" && zip -r -q -X "$ZIP" .)
env -u PYTHONPATH /usr/bin/python3 - "$ROOT/updater/plugins.json" "$ZIP" "$UPVER" "$MIN_APP" "$REPO" <<'PY'
import hashlib,json,os,sys
p,zip_path,ver,minapp,repo=sys.argv[1:6]
cat=json.load(open(p,encoding='utf-8')) if os.path.exists(p) else {}
cat['castplus']={"version":ver,"minAppVersion":minapp,
 "url":f"https://github.com/zlizpro/eaves-sparrow/releases/download/plugin-castplus-{ver}/castplus-plugin-{ver}.zip",
 "sha256":hashlib.sha256(open(zip_path,'rb').read()).hexdigest(),"size":os.path.getsize(zip_path)}
json.dump(cat,open(p,'w',encoding='utf-8'),ensure_ascii=False,indent=2)
print('plugins.json updated: castplus v'+ver)
PY
echo "built: $ZIP ($(stat -f%z "$ZIP") bytes)"
echo "下一步（手动）：gh release create plugin-castplus-$UPVER '$ZIP' -R zlizpro/eaves-sparrow -t 'Cast+ plugin $UPVER' && 提交并推送 updater/plugins.json；宿主启动/定时检查会自动升级已装插件。"
