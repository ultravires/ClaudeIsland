#!/bin/sh
# 同 run-hook.sh：为控制脚本找到 node 并执行。
DIR="$(cd "$(dirname "$0")" && pwd 2>/dev/null)" || exit 0

NODE="$(command -v node 2>/dev/null || true)"
if [ ! -x "$NODE" ]; then
  for c in /opt/homebrew/bin/node /usr/local/bin/node "$HOME/.local/bin/node" "$HOME/.volta/bin/node"; do
    if [ -x "$c" ]; then NODE="$c"; break; fi
  done
fi
[ -x "$NODE" ] || { echo "claude-island: 未找到 node"; exit 1; }

exec "$NODE" "$DIR/island-ctl.mjs" "$@"
