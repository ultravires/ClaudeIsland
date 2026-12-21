---
description: 查看或控制 Claude Island 灵动岛（status / open / quit / clear / doctor）
argument-hint: "[status|open|quit|clear|doctor]"
allowed-tools: Bash(bash:*), Bash(node:*)
---

用户想查看或控制 Claude Island（在 macOS 顶部灵动岛展示 Claude Code 运行状态的悬浮面板）。

请运行下面的命令（参数为空时默认 `status`），然后把输出用简体中文简要汇报给用户：

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-ctl.sh" ${ARGUMENTS:-status}
```

可用子命令：
- `status`：列出当前各会话的运行状态（默认）
- `open`：启动灵动岛 App
- `quit`：退出灵动岛 App
- `clear`：清空 App 内存中的全部会话状态
- `doctor`：检查安装是否完整
