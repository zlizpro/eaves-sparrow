#!/bin/bash
# 檐雀插件打包脚本（libmpv 内嵌播放器 / cast-receiver Google Cast 接收器）
#
# 用法: Scripts/build_plugin.sh [all|libmpv|cast-receiver] [plugin-version]
#   例: Scripts/build_plugin.sh all 1.0.0
#
# 产物:
#   ~/dev/eavesparrow-release/libmpv-plugin-<ver>.zip
#   ~/dev/eavesparrow-release/cast-receiver-plugin-<ver>.zip
# 并更新 updater/plugins.json（按插件版本更新对应条目，URL 指向 release tag plugin-<id>-<ver>）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

REPO="zlizpro/eaves-sparrow"
OUT="$HOME/dev/eavesparrow-release"
WHAT="${1:-all}"
VER="${2:-1.0.0}"
MIN_APP="$(grep -m1 'MARKETING_VERSION' EavesSparrow.xcodeproj/project.pbxproj | sed 's/[^0-9.]//g')"
[ -n "$MIN_APP" ] || MIN_APP="0.2.8"

mkdir -p "$OUT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

ensure_signed() { # $1 = file
  if ! codesign --verify "$1" >/dev/null 2>&1; then
    codesign --force -s - "$1" >/dev/null 2>&1 || true
  fi
}

write_manifest() { # $1=dir $2=id $3=name
  cat > "$1/manifest.json" <<EOF
{
  "id": "$2",
  "name": "$3",
  "version": "$VER",
  "minAppVersion": "$MIN_APP"
}
EOF
}

build_libmpv() {
  local d="$TMP/libmpv"
  mkdir -p "$d"
  cp "$ROOT"/Vendor/CastResources/Frameworks/*.dylib "$d/"
  write_manifest "$d" "libmpv" "Embedded player (libmpv)"
  for f in "$d"/*.dylib; do ensure_signed "$f"; done
  local zip="$OUT/libmpv-plugin-$VER.zip"
  rm -f "$zip"
  (cd "$d" && zip -r -q -X "$zip" .)
  echo "built $zip ($(stat -f%z "$zip") bytes)"
}

build_cast() {
  local d="$TMP/cast-receiver"
  mkdir -p "$d"
  cp "$ROOT/Vendor/CastResources/bin/cast-receiver" "$d/cast-receiver"
  chmod 755 "$d/cast-receiver"
  ensure_signed "$d/cast-receiver"
  write_manifest "$d" "cast-receiver" "Google Cast receiver"
  local zip="$OUT/cast-receiver-plugin-$VER.zip"
  rm -f "$zip"
  (cd "$d" && zip -r -q -X "$zip" .)
  echo "built $zip ($(stat -f%z "$zip") bytes)"
}

[ "$WHAT" = "all" -o "$WHAT" = "libmpv" ] && build_libmpv
[ "$WHAT" = "all" -o "$WHAT" = "cast-receiver" ] && build_cast

# update updater/plugins.json
env -u PYTHONPATH /usr/bin/python3 - "$ROOT" "$OUT" "$VER" "$MIN_APP" "$REPO" "$WHAT" <<'PY'
import sys, os, json, hashlib
root, out, ver, minapp, repo, what = sys.argv[1:7]
p = os.path.join(root, 'updater', 'plugins.json')
cat = {}
if os.path.exists(p):
    try: cat = json.load(open(p, encoding='utf-8'))
    except Exception: cat = {}
def entry(pid, zname):
    zp = os.path.join(out, zname)
    h = hashlib.sha256(open(zp, 'rb').read()).hexdigest()
    return {
        "version": ver,
        "minAppVersion": minapp,
        "url": f"https://github.com/{repo}/releases/download/plugin-{pid}-{ver}/{zname}",
        "sha256": h,
        "size": os.path.getsize(zp),
    }
if what in ('all', 'libmpv'):
    cat['libmpv'] = entry('libmpv', f'libmpv-plugin-{ver}.zip')
if what in ('all', 'cast-receiver'):
    cat['cast-receiver'] = entry('cast-receiver', f'cast-receiver-plugin-{ver}.zip')
json.dump(cat, open(p, 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
print('plugins.json updated:', ', '.join(f"{k} v{v['version']}" for k, v in cat.items()))
PY
