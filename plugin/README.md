# island-status（Claude Island 插件）

在 macOS 屏幕顶部以「灵动岛」悬浮胶囊实时展示 Claude Code 会话状态：正在运行什么工具、是否在等待授权、是否刚完成任务。

## 它做什么

- 通过 hooks 监听 12 类 Claude Code 生命周期事件（SessionStart、UserPromptSubmit、PreToolUse、PostToolUse、PostToolUseFailure、PermissionRequest、Notification、Stop、SubagentStart、SubagentStop、PreCompact、SessionEnd）。
- 把原始 hook 事件通过 `~/.claude/island/island.sock` 发给 macOS App `ClaudeIsland.app`，由 App 在内存中折叠并展示会话状态（不写任何会话 JSON 文件）。
- 会话开始时自动拉起 `~/Applications/ClaudeIsland.app`（可在 `~/.claude/island/config.json` 中设置 `"autoLaunch": false` 关闭）。
- 提供 `/island` 命令（status / open / quit / clear / doctor）与 `claude-island` 排障技能。

## 安装与依赖

本插件需配合 Claude Island 项目中的原生 App 使用。请在项目根目录运行 `bash scripts/install.sh`（或先 `claude plugin marketplace add ~/Workspaces/SwiftProjects/ClaudeIsland`，再在 Claude Code 里执行 `/plugin install island-status@claude-island-local`）。脚本会构建并安装 `~/Applications/ClaudeIsland.app`、注册本地 market 并安装本插件。需要 Node.js（hook 处理器）与 macOS 14+。

## 配置

`~/.claude/island/config.json`：`autoLaunch`、`hideWhenIdle`、`doneDisplaySeconds`、`staleMinutes`、`maxVisibleSessions`、`screen`。环境变量 `CLAUDE_ISLAND_DIR` 可覆盖状态目录，`CLAUDE_ISLAND_DEBUG=1` 记录原始事件到 `hook-debug.log`。

## 排障

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-ctl.sh" doctor
bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-ctl.sh" status
```

所有 hook 处理器异常都会静默退出 `exit 0`，不会阻塞或破坏 Claude Code 会话。
