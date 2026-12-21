#!/usr/bin/env bash
# 构建 ClaudeIsland.app（release）、生成 Info.plist、ad-hoc 签名，并安装到 ~/Applications。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ClaudeIsland"
VERSION="${VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SKIP_INSTALL="${SKIP_INSTALL:-0}"
DIST="$ROOT/dist/$APP_NAME.app"
BUILD_BIN="$ROOT/app/.build/release/$APP_NAME"
INSTALL_DIR="$HOME/Applications"
INSTALL_APP="$INSTALL_DIR/$APP_NAME.app"

echo "[1/4] swift build -c release"
(cd "$ROOT/app" && swift build -c release)

echo "[2/4] 组装 $APP_NAME.app"
rm -rf "$DIST"
mkdir -p "$DIST/Contents/MacOS" "$DIST/Contents/Resources"
cp "$BUILD_BIN" "$DIST/Contents/MacOS/$APP_NAME"
if [ -f "$ROOT/assets/AppIcon.icns" ]; then
  cp "$ROOT/assets/AppIcon.icns" "$DIST/Contents/Resources/AppIcon.icns"
fi

cat > "$DIST/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>Claude Island</string>
    <key>CFBundleExecutable</key>
    <string>ClaudeIsland</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>dev.ultravires.claude-island</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>ClaudeIsland</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "[3/4] ad-hoc 签名"
codesign --force --deep --sign - "$DIST" >/dev/null 2>&1
codesign --verify --deep --strict "$DIST"

if [ "$SKIP_INSTALL" = "1" ]; then
  echo "[4/4] SKIP_INSTALL=1，跳过安装（仅保留 dist 产物）"
  exit 0
fi

echo "[4/4] 安装到 $INSTALL_APP"
mkdir -p "$INSTALL_DIR"
if [ -f "$HOME/.claude/island/app.pid" ]; then
  OLD_PID="$(cat "$HOME/.claude/island/app.pid" 2>/dev/null || true)"
  if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
    kill "$OLD_PID" 2>/dev/null || true
    sleep 0.3
  fi
fi
rm -rf "$INSTALL_APP"
cp -R "$DIST" "$INSTALL_APP"
echo "完成：$INSTALL_APP (v$VERSION)"
