#!/usr/bin/env bash
# 一键安装：构建 App → 注册本地 marketplace → 安装并启用 claude-island 插件。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "==> 1/3 构建并安装 ClaudeIsland.app"
bash "$ROOT/scripts/build-app.sh"

echo "==> 2/3 注册本地插件市场 claude-island-local"
if claude plugin marketplace list 2>/dev/null | grep -q "claude-island-local"; then
  echo "    市场已存在，跳过注册（如需更新可运行 claude plugin marketplace update claude-island-local）"
else
  claude plugin marketplace add "$ROOT"
fi

echo "==> 3/3 安装并启用插件 island-status"
claude plugin install island-status@claude-island-local --scope user

echo
echo "安装完成。"
echo "  · 新开的 Claude Code 会话会通过 hooks 自动写入状态，并在 SessionStart 时拉起灵动岛。"
echo "  · 当前已打开的会话可输入 /reload-plugins 或在插件面板中重载后生效。"
echo "  · 立即体验：在 Claude Code 中运行 /island open，或直接执行："
echo "      bash \"$ROOT/plugin/scripts/run-ctl.sh\" open"
