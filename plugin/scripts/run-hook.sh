#!/bin/sh
# 查找 node 并执行 hook 处理器。
# Claude Code 可能从 Dock/Finder 启动，PATH 不一定包含 fnm/homebrew 的 node，
# 因此这里做一次兜底查找；任何失败都静默退出 0，绝不阻塞会话。
DIR="$(cd "$(dirname "$0")" && pwd 2>/dev/null)" || exit 0

NODE="$(command -v node 2>/dev/null || true)"
if [ ! -x "$NODE" ]; then
  for c in /opt/homebrew/bin/node /usr/local/bin/node "$HOME/.local/bin/node" "$HOME/.volta/bin/node"; do
    if [ -x "$c" ]; then NODE="$c"; break; fi
  done
fi
[ -x "$NODE" ] || exit 0

exec "$NODE" "$DIR/island-hook.mjs"
