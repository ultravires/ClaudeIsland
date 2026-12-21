#!/usr/bin/env bash
# 构建 ClaudeIsland.app 并打包为可分发的 DMG（含 Applications 拖拽安装快捷方式）。
# 用法：VERSION=0.1.0 bash scripts/build-dmg.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ClaudeIsland"
VERSION="${VERSION:-0.1.0}"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
DMG_NAME="$APP_NAME-$VERSION.dmg"
DMG="$DIST/$DMG_NAME"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/claude-island-dmg.XXXXXX")"

cleanup() { rm -rf "$STAGE"; }
trap cleanup EXIT

echo "==> 构建 $APP_NAME v$VERSION"
VERSION="$VERSION" SKIP_INSTALL=1 bash "$ROOT/scripts/build-app.sh"

echo "==> 准备 DMG 内容"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

echo "==> 生成 $DMG"
rm -f "$DMG" "$DMG.sha256"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  "$DMG" >/dev/null

echo "==> 生成 SHA256"
(cd "$DIST" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")

echo "完成：$DMG"
cat "$DMG.sha256"
