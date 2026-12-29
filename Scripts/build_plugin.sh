#!/bin/bash
# 檐雀插件打包脚本（libmpv / cast-receiver / lvguo-core / live 电视直播）
#
# 用法: Scripts/build_plugin.sh [all|libmpv|cast-receiver|lvguo-core|live|feature-notes|feature-todo|feature-clipboard] [plugin-version]
#   例: Scripts/build_plugin.sh all 1.0.0
#   例: MIN_APP=0.3.37 Scripts/build_plugin.sh feature-notes 1.0.0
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
MIN_APP="${MIN_APP:-$(grep -m1 'MARKETING_VERSION' EavesSparrow.xcodeproj/project.pbxproj | sed 's/[^0-9.]//g')}"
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

build_lvguo() {
  # lvguo-core (GPL-3.0) macOS dylibs from the upstream release core-v1.5.2 (§ pinned sha256)
  local d="$TMP/lvguo-core"
  mkdir -p "$d"
  local ver="${LVGUO_CORE_VERSION:-1.5.2}"
  local tag="core-v${ver}"
  local -a files=("lvguo-core-macos-aarch64.dylib" "lvguo-core-macos-x86_64.dylib")
  local -a shas=("fc15a30df7685c95c291485376b812538beb20c2a451232bb6fe4e3c81a19d9d" "27ef2011284677dccde0ab9c45185b615dca25ed19a2943daad2bc3499e63850")
  for i in 0 1; do
    local f="${files[$i]}" want="${shas[$i]}"
    local cached="$HOME/.cache/eaves-plugins/$ver/$f"
    if [ ! -f "$cached" ]; then
      mkdir -p "$(dirname "$cached")"
      curl -fsSL -o "$cached" "https://github.com/Amor5207/lvguo-core/releases/download/$tag/$f"
    fi
    local got; got="$(shasum -a 256 "$cached" | awk '{print $1}')"
    [ "$got" = "$want" ] || { echo "sha256 mismatch for $f ($got != $want)" >&2; exit 1; }
    cp "$cached" "$d/$f"
    ensure_signed "$d/$f"
  done
  write_manifest "$d" "lvguo-core" "GuoDuo core (lvguo-core)"
  local zip="$OUT/lvguo-core-plugin-$VER.zip"
  rm -f "$zip"
  (cd "$d" && zip -r -q -X "$zip" .)
  echo "built $zip ($(stat -f%z "$zip") bytes)"
}

build_live() {
  # 电视直播插件：LivePlugin/main.swift 编译成 CLI（来源发现/验证/频道列表）
  local d="$TMP/live"
  mkdir -p "$d"
  swiftc -O "$ROOT/LivePlugin/main.swift" -o "$d/eaves-live"
  chmod 755 "$d/eaves-live"
  ensure_signed "$d/eaves-live"
  write_manifest "$d" "live" "Live TV (电视直播)"
  local zip="$OUT/live-plugin-$VER.zip"
  rm -f "$zip"
  (cd "$d" && zip -r -q -X "$zip" .)
  echo "built $zip ($(stat -f%z "$zip") bytes)"
}

build_castplus() {
  # Cast+（华为鸿蒙无线投屏）接收内核：~/dev/eaves-castplus（jseparator/CastPlus fork，MIT）
  local d="$TMP/castplus"
  mkdir -p "$d"
  local src="${CASTPLUS_SRC:-$HOME/dev/eaves-castplus}"
  local tc="$HOME/.rustup/toolchains/stable-aarch64-apple-darwin"
  [ -d "$src" ] || { echo "missing CastPlus source: $src" >&2; exit 1; }
  RUSTC="$tc/bin/rustc" "$tc/bin/cargo" build --release --manifest-path "$src/Cargo.toml" --target aarch64-apple-darwin -j 4
  RUSTC="$tc/bin/rustc" "$tc/bin/cargo" build --release --manifest-path "$src/Cargo.toml" --target x86_64-apple-darwin -j 4
  lipo -create "$src/target/aarch64-apple-darwin/release/castplus-discovery" \
               "$src/target/x86_64-apple-darwin/release/castplus-discovery" \
               -output "$d/eaves-castplus"
  chmod 755 "$d/eaves-castplus"
  ensure_signed "$d/eaves-castplus"
  [ -f "$src/LICENSE" ] && cp "$src/LICENSE" "$d/LICENSE-CastPlus.txt"
  write_manifest "$d" "castplus" "Cast+ (HarmonyOS projection)"
  local zip="$OUT/castplus-plugin-$VER.zip"
  rm -f "$zip"
  (cd "$d" && zip -r -q -X "$zip" .)
  echo "built $zip ($(stat -f%z "$zip") bytes)"
}

build_feature() { # $1 = short (notes|todo|clipboard|messauto) — 交给 MacPluginKit 的构建脚本（双架构+lipo+签名+zip）
  MIN_APP="$MIN_APP" "$HOME/dev/MacPluginKit/Scripts/build_feature_plugin.sh" "feature-$1" "$VER"
}

[ "$WHAT" = "all" -o "$WHAT" = "libmpv" ] && build_libmpv
[ "$WHAT" = "all" -o "$WHAT" = "cast-receiver" ] && build_cast
[ "$WHAT" = "all" -o "$WHAT" = "lvguo-core" ] && build_lvguo
[ "$WHAT" = "all" -o "$WHAT" = "live" ] && build_live
[ "$WHAT" = "all" -o "$WHAT" = "castplus" ] && build_castplus
[ "$WHAT" = "feature-notes" ] && build_feature notes
[ "$WHAT" = "feature-todo" ] && build_feature todo
[ "$WHAT" = "feature-clipboard" ] && build_feature clipboard
[ "$WHAT" = "feature-messauto" ] && build_feature messauto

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
if what in ('all', 'live'):
    cat['live'] = entry('live', f'live-plugin-{ver}.zip')
if what in ('all', 'castplus'):
    cat['castplus'] = entry('castplus', f'castplus-plugin-{ver}.zip')
if what in ('all', 'lvguo-core'):
    # plugin version tracks the upstream lvguo-core version (1.5.1), not the generic plugin VER
    lver = os.environ.get('LVGUO_CORE_VERSION', '1.5.1')
    zname = f'lvguo-core-plugin-{ver}.zip'
    zp = os.path.join(out, zname)
    h = hashlib.sha256(open(zp, 'rb').read()).hexdigest()
    cat['lvguo-core'] = {
        "version": lver,
        "minAppVersion": minapp,
        "url": f"https://github.com/{repo}/releases/download/plugin-lvguo-core-{ver}/{zname}",
        "sha256": h,
        "size": os.path.getsize(zp),
    }
for fid in ('feature-notes', 'feature-todo', 'feature-clipboard', 'feature-messauto'):
    if what in ('all', fid):
        cat[fid] = entry(fid, f'{fid}-plugin-{ver}.zip')
json.dump(cat, open(p, 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
print('plugins.json updated:', ', '.join(f"{k} v{v['version']}" for k, v in cat.items()))
PY
