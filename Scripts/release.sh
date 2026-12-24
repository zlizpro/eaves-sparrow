#!/bin/bash
# 檐雀一键发版脚本（ad-hoc 签名）
#
# 用法: Scripts/release.sh <version> <build> [--notes "<摘要>"] [--notes-file <md>] [--skip-build]
#   例: Scripts/release.sh 0.1.2 3 --notes "修复若干问题"
#
# 流程:
#   0) 工作区必须干净
#   1) Release 构建 (xcodebuild, CODE_SIGN_IDENTITY=-)
#   2) 校验构建产物 Info.plist 版本 == 参数（先改 pbxproj 的 MARKETING_VERSION / CURRENT_PROJECT_VERSION）
#   3) ditto 打 zip 到 ~/dev/eavesparrow-release/EavesSparrow-<version>.zip
#   4) Scripts/sparkle_appcast.py：签名写 updater/appcast.xml
#   5) 提交 appcast、推送 main 与 tag
#   6) 等 GitHub Pages 部署并校验 feed；gh release create 上传 zip；校验资产可下载
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

REPO="zlizpro/eaves-sparrow"
OUT_DIR="$HOME/dev/eavesparrow-release"
KEY="$HOME/.config/eavesparrow/sparkle_private_key"
SIGN_ID="${SIGN_ID:-Eaves Sparrow Signing}"   # 稳定自签签名身份（不要用 ad-hoc：cdhash 一变 TCC 权限全失效）
DERIVED=".xcodebuild-dd-release"
APP="$DERIVED/Build/Products/Release/EavesSparrow.app"
FEED="https://zlizpro.github.io/eaves-sparrow/appcast.xml"

if [ $# -lt 2 ]; then
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
  exit 1
fi

VERSION="$1"; BUILD="$2"; shift 2

NOTES=""; NOTES_FILE=""; SKIP_BUILD=0
while [ $# -gt 0 ]; do
  case "$1" in
    --notes) NOTES="$2"; shift 2 ;;
    --notes-file) NOTES_FILE="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    *) echo "未知参数: $1"; exit 1 ;;
  esac
done

TAG="v$VERSION"
ZIP="$OUT_DIR/EavesSparrow-$VERSION.zip"
DL_URL="https://github.com/$REPO/releases/download/$TAG/EavesSparrow-$VERSION.zip"

[ -n "$NOTES" ] || NOTES="檐雀 $TAG"

# Release notes 文件：优先 --notes-file，否则用已有 RELEASE_NOTES_<tag>.md，否则生成一份
if [ -n "$NOTES_FILE" ] && [ -f "$NOTES_FILE" ]; then
  RELEASE_NOTES="$NOTES_FILE"
else
  RELEASE_NOTES="$OUT_DIR/RELEASE_NOTES_$TAG.md"
  if [ ! -f "$RELEASE_NOTES" ]; then
    mkdir -p "$OUT_DIR"
    printf '# 檐雀 %s\n\n%s\n' "$TAG" "$NOTES" > "$RELEASE_NOTES"
  fi
fi

echo "== 檐雀发版 $TAG (build $BUILD)"

# 0) 工作区干净
if [ -n "$(git status --porcelain)" ]; then
  echo "✗ 工作区不干净，先提交/清理："
  git status --short
  exit 1
fi

# 1) Release 构建
if [ "$SKIP_BUILD" = "0" ]; then
  echo "== 1/6 Release 构建"
  BLOG="$(mktemp -t eavesparrow-build)"
  if ! xcodebuild -project EavesSparrow.xcodeproj -scheme eavesparrow -configuration Release \
      -destination 'platform=macOS' -derivedDataPath "$DERIVED" build \
      >"$BLOG" 2>&1; then
    echo "✗ 构建失败："
    grep -E "error:" "$BLOG" | tail -8
    exit 1
  fi
  grep -q "BUILD SUCCEEDED" "$BLOG" || { echo "✗ 构建未成功："; tail -15 "$BLOG"; exit 1; }
  echo "   BUILD SUCCEEDED"
else
  echo "== 1/6 跳过构建（--skip-build）"
fi

# 2) 版本校验
GOT_V="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
GOT_B="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")"
if [ "$GOT_V" != "$VERSION" ] || [ "$GOT_B" != "$BUILD" ]; then
  echo "✗ 构建产物版本是 $GOT_V ($GOT_B)，与参数 $VERSION ($BUILD) 不符。"
  echo "  请先改 EavesSparrow.xcodeproj 的 MARKETING_VERSION=$VERSION / CURRENT_PROJECT_VERSION=$BUILD 再重跑。"
  exit 1
fi
echo "== 2/6 版本校验通过: $GOT_V ($GOT_B)"
echo "   签名: $(codesign -dv --verbose=2 "$APP" 2>&1 | grep -m1 "^Authority=" || echo "未找到 Authority（检查签名）")"

# 3) 打 zip
echo "== 3/6 打包 zip"
mkdir -p "$OUT_DIR"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
du -h "$ZIP" | awk '{print "   " $1, $2}'

# 4) appcast 条目
echo "== 4/6 appcast 签名"
KEY_ARG=""
[ -f "$KEY" ] && KEY_ARG="--key-file $KEY"
env -u PYTHONPATH python3 Scripts/sparkle_appcast.py \
  --version "$VERSION" --build "$BUILD" --zip "$ZIP" \
  --download-url "$DL_URL" --notes "$NOTES" $KEY_ARG

# 5) 提交并推送
echo "== 5/6 提交并推送"
if [ -n "$(git status --porcelain updater/appcast.xml)" ]; then
  git add updater/appcast.xml
  git commit -q -m "release: $TAG (appcast)"
fi
git push origin main
if ! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  git tag "$TAG"
fi
git push origin "$TAG" >/dev/null 2>&1 || true

# 6) 等 Pages 部署、建 Release、校验
echo "== 6/6 校验 feed & 建 Release"
OK=""
for _ in $(seq 1 12); do
  if curl -sS -m 8 "$FEED" 2>/dev/null | grep -q "<sparkle:shortVersionString>$VERSION<"; then OK=1; break; fi
  sleep 5
done
if [ -n "$OK" ]; then
  echo "   feed 已包含 $VERSION ✓"
else
  echo "   ⚠️ feed 未在 60s 内出现 ${VERSION}（Pages 可能还在部署，稍后手动 curl $FEED 确认）"
fi

if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
  echo "   Release $TAG 已存在（跳过创建）"
else
  gh release create "$TAG" "$ZIP" -R "$REPO" --target main --title "檐雀 $TAG" --notes-file "$RELEASE_NOTES" | tail -1
fi
curl -sSL -m 30 -o /dev/null -w "   资产: HTTP %{http_code}, %{size_download} bytes\n" "$DL_URL"
echo "== 完成: $TAG"
