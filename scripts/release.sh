#!/usr/bin/env bash
# 一键发布：构建并校验 DMG → 打 tag → 推送分支与 tag → 创建 GitHub Release 并上传产物。
# 用法：bash scripts/release.sh 0.1.0
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-0.1.0}"
TAG="v$VERSION"
REPO="${GH_REPO:-ultravires/ClaudeIsland}"
DMG_NAME="ClaudeIsland-$VERSION.dmg"
NOTES_FILE="$ROOT/docs/releases/$TAG.md"

if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  echo "工作区有未提交的改动，请先提交后再发布：" >&2
  git -C "$ROOT" status --short >&2
  exit 1
fi

if git -C "$ROOT" rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  echo "本地已存在 tag $TAG，请换用新的版本号或先删除旧 tag。" >&2
  exit 1
fi

if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
  echo "GitHub 上已存在 release $TAG，请换用新的版本号。" >&2
  exit 1
fi

VERSION="$VERSION" bash "$ROOT/scripts/build-dmg.sh"
(cd "$ROOT/dist" && shasum -a 256 -c "$DMG_NAME.sha256")

BRANCH="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD)"
if [ "$BRANCH" = "HEAD" ]; then
  echo "当前处于 detached HEAD，无法确定要推送的分支。" >&2
  exit 1
fi

git -C "$ROOT" tag -a "$TAG" -m "Release $TAG"
git -C "$ROOT" push origin "$BRANCH"
git -C "$ROOT" push origin "$TAG"

if [ -f "$NOTES_FILE" ]; then
  NOTES_ARGS=(--notes-file "$NOTES_FILE")
else
  NOTES_ARGS=(--generate-notes)
fi

gh release create "$TAG" \
  "$ROOT/dist/$DMG_NAME" \
  "$ROOT/dist/$DMG_NAME.sha256" \
  -R "$REPO" \
  --title "Claude Island $TAG" \
  --verify-tag \
  "${NOTES_ARGS[@]}"

echo "已发布：https://github.com/$REPO/releases/tag/$TAG"
