---
name: claude-island
description: Claude Island 灵动岛状态面板的说明与排障。当用户询问“灵动岛不显示”“Claude Island 状态/怎么用/怎么退出/如何配置”或要求查看灵动岛运行状态时使用。
---

# Claude Island

本插件通过 Claude Code hooks 把会话事件经 `~/.claude/island/island.sock` 实时发给 macOS App
`~/Applications/ClaudeIsland.app`，由 App 在内存中维护状态并在系统菜单栏显示实时状态图标；点击菜单栏图标时在屏幕顶部中央弹出状态面板（不写会话状态文件）。

## 常用操作

用 Bash 运行：

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-ctl.sh" status   # 查看会话状态
bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-ctl.sh" open     # 启动灵动岛
bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-ctl.sh" quit     # 退出灵动岛
bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-ctl.sh" doctor   # 自检
```

## 排障

1. 先运行 `doctor`：确认状态目录、App 二进制存在且 `autoLaunch` 不为 `false`。
2. 会话状态不更新：确认插件已启用（`claude plugin list`），且 Hook 在 `/hooks` 中可见；
   可设置环境变量 `CLAUDE_ISLAND_DEBUG=1` 后把原始事件写入 `~/.claude/island/hook-debug.log`。
   App 重启后内存状态会清空，等待该会话的下一次 hook 事件即可恢复。
3. App 未自动启动：手动 `open`，或检查 `~/Applications/ClaudeIsland.app` 是否存在（重新运行项目里的 `scripts/install.sh`）。
4. 配置项在 `~/.claude/island/config.json`：`autoLaunch`、`hideWhenIdle`、`doneDisplaySeconds`、`staleMinutes`、`maxVisibleSessions`、`screen`、`menuBarMode`（面板光晕样式，默认 `true`）。默认不展示悬浮胶囊，左键点击菜单栏图标弹出状态面板，面板失去焦点自动隐藏；右键点击菜单栏图标打开功能菜单。
5. 状态含义：`working` 执行中、`waiting` 等待授权/回答、`done` 刚完成（几秒后自动收起）、`idle` 已就绪等待输入（面板中显示空闲会话，`hideWhenIdle: true` 时隐藏）。
