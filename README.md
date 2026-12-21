# Claude Island · 在 macOS 灵动岛查看 Claude Code 任务状态

> 一个 Claude Code 插件 + 原生 macOS App：把所有 Claude Code 会话的实时状态（正在编辑什么文件、跑什么命令、是否在等你授权、是否已完成）汇总在菜单栏图标中；点击菜单栏图标时在菜单栏下方居中弹出状态面板。

![多会话展开效果](docs/snapshots/preview-multi-expanded.png)

## 特性

- **实时**：通过 Claude Code 插件 hooks 捕获 12 类生命周期事件（会话开始、提问、工具调用前后、授权请求、通知、子代理、上下文压缩、完成、会话结束），经本地 Unix socket 即时送入 App，状态只在内存中折叠，不写会话文件。
- **默认隐藏、按需弹出**：默认不在屏幕上展示任何悬浮胶囊，只在系统菜单栏显示状态图标（思考中橙色旋转圈 / 等待授权黄色举手 / 刚完成绿色圆点，几秒后恢复单色应用图标药丸）。**左键点击**菜单栏图标，才会在屏幕顶部中央弹出状态面板（列出各会话的项目、模型、当前活动、耗时与任务摘要）；面板**失去焦点**（点击其他应用或桌面）、按 Esc 或再次点击图标即自动隐藏。**右键点击**（或 Control 点击）菜单栏图标弹出功能菜单：显示/隐藏状态面板、重新加载配置、清除已完成会话、退出。
- **多会话**：同时运行多个 Claude Code 会话时自动聚合展示（等待确认 > 运行中 > 已完成 排序，最多 5 行，溢出提示）。
- **状态区分**：运行中（橙色动态圈旋转）、等待授权/回答（黄色举手 + 高亮行）、刚完成（绿色圆点，默认 6 秒后恢复默认应用图标）、空闲（显示默认应用图标；`hideWhenIdle: true` 时不在面板中列出）。
- **零侵入**：任何 hook 异常都被吞掉并 `exit 0`；不依赖外部 npm 包；状态目录权限 700、socket 600，磁盘上不残留任何会话状态。完成后 6 秒绿点自动恢复为默认应用图标；面板默认不占屏幕、不拦截点击。
- **空闲零唤醒**：没有会话时不挂任何定时器，只阻塞等待 socket 事件；有进行中会话时按秒刷新耗时，并在 done 恢复默认图标、状态保留期到期等时刻按需调度一次性定时器。
- **自动拉起**：hook 发现 App 未运行时自动后台启动并短暂重试投递（`config.json` 可关闭）。

| 状态 | 菜单栏图标 | 状态面板/胶囊预览（离屏） | 说明 |
| --- | --- | --- | --- |
| 运行中 | ![icon-working](docs/snapshots/preview-icon-working.png) | ![working](docs/snapshots/preview-single-working.png) | 橙色旋转圈；状态面板行显示当前活动 + 项目名 + 模型 + 本轮耗时 |
| 等待授权 | ![icon-waiting](docs/snapshots/preview-icon-waiting.png) | ![waiting](docs/snapshots/preview-single-waiting.png) | 黄色举手；面板行高亮并显示等待原因 |
| 刚完成 | ![icon-done](docs/snapshots/preview-icon-done.png) | ![done](docs/snapshots/preview-single-done.png) | 绿色圆点，几秒后恢复默认应用图标；面板显示「任务完成」与回复摘要 |
| 多会话 | ![icon-multi](docs/snapshots/preview-icon-multi.png) | ![multi](docs/snapshots/preview-multi-collapsed.png) | 菜单栏图标按 等待 > 运行中 > 已完成 取聚合状态；面板汇总各状态数量并按优先级列出会话 |
| 空闲（默认） | ![icon-idle](docs/snapshots/preview-icon-idle.png) | ![idle](docs/snapshots/preview-idle.png) | 菜单栏恢复单色应用图标药丸（`hideWhenIdle: true` 时面板不列出空闲会话） |

上表「图标/胶囊」列由 `--snapshot` 离屏渲染生成，用于文档预览；实时 App 默认不展示悬浮胶囊，只有点击菜单栏图标才弹出状态面板。子代理会在面板会话行右侧显示 `👥 2` 徽章（见 `preview-single-subagents.png`），展开面板与溢出态预览见 [`docs/snapshots/`](docs/snapshots/)。

## 工作原理

```
Claude Code 会话
   │  12 类 hook 事件（stdin JSON）
   ▼
plugin/scripts/run-hook.sh → island-hook.mjs
   │  仅转发原始事件（不保存状态、不写文件）
   ▼
~/.claude/island/island.sock                  ← Unix domain socket（0600）
   │  App 侧 EventReducer 在内存中折叠状态
   │  SessionRegistry 持有唯一状态源、过滤/排序/截断（SnapshotBuilder）
   ▼
ClaudeIsland.app（SwiftUI + AppKit NSPanel，level = .statusBar）
   │  ImageRenderer 离屏渲染（--snapshot）
   ▼
菜单栏状态图标（默认唯一常驻界面）──左键点击──▶ 屏幕顶部居中的状态面板（失去焦点自动隐藏）
```

### 状态机

```
SessionStart ──▶ idle ──(UserPromptSubmit)──▶ working ──(PreToolUse)──▶ working[工具名]
                   ▲                             │  ▲                      │
                   │                             │  └──(PostToolUse)───────┘
          (idle_prompt 通知)                      │
                   │                             ├─(AskUserQuestion / ExitPlanMode / PermissionRequest / permission_prompt)──▶ waiting
                   │                             │                                                │
                   │                             │◀────────(PostToolUse / 用户回答后继续)──────────┘
                   │                             ├─(SubagentStart/Stop) 子代理计数 ±1
                   │                             ├─(PreCompact) 压缩上下文…
                   └──(Stop) done ◀──────────────┘（6 秒后自动收起）
SessionEnd ──▶ ended（App 隐藏，60 秒后从内存清理）
```

## 目录结构

```
ClaudeIsland/
├── .claude-plugin/marketplace.json   本地插件市场清单（claude-island-local）
├── plugin/                           Claude Code 插件（名为 island-status）
│   ├── .claude-plugin/plugin.json
│   ├── .claude-plugin/icon.png
│   ├── hooks/hooks.json              12 类事件统一指向 run-hook.sh
│   ├── scripts/island-hook.mjs       事件采集 + socket 转发 + 自动拉起 App
│   ├── scripts/island-ctl.mjs        控制脚本 status/open/quit/clear/doctor（经 socket 查询）
│   ├── scripts/run-hook.sh · run-ctl.sh   node 路径兜底
│   ├── commands/island.md            /island 斜杠命令
│   ├── skills/claude-island/SKILL.md 使用与排障说明
│   └── tests/island-hook.test.mjs    Node 单测（11 项）
├── app/                              Swift Package（macOS 14+）
│   ├── Sources/IslandCore/           模型、事件折叠、内存会话表、socket 服务、快照过滤、布局计算
│   ├── Sources/ClaudeIsland/         AppKit 面板、SwiftUI 视图、离屏快照
│   └── Tests/IslandCoreTests/        XCTest（42 项）
├── scripts/build-app.sh              构建 .app 并安装到 ~/Applications
├── scripts/build-dmg.sh              构建 .app 并打包为 DMG（含 SHA256）
├── scripts/release.sh                构建 DMG 并发布到 GitHub Release
├── scripts/install.sh                构建 + 注册市场 + 安装插件
├── assets/                           App 图标
└── docs/snapshots/                   各状态预览图
```

## 安装

### 下载 DMG（GitHub Releases）

前往 [Releases](https://github.com/ultravires/ClaudeIsland/releases) 下载最新版 `ClaudeIsland-<版本>.dmg`，打开后把 `ClaudeIsland.app` 拖入 Applications 文件夹。

App 使用 ad-hoc 签名，首次启动若被 Gatekeeper 拦截，可右键选择「打开」，或执行：

```bash
xattr -dr com.apple.quarantine /Applications/ClaudeIsland.app
```

可用同目录下的 `.sha256` 文件校验下载：

```bash
shasum -a 256 -c ClaudeIsland-<版本>.dmg.sha256
```

> DMG 仅包含 App；Claude Code 插件（`island-status`）仍需按下方「从源码安装」注册。

### 从源码安装（App + 插件）

前置：macOS 14+、Xcode 命令行工具（Swift 5.9+）、Node.js、Claude Code 2.x。

```bash
cd ~/Workspaces/SwiftProjects/ClaudeIsland
bash scripts/install.sh
```

脚本会：

1. `swift build -c release` 并组装 `ClaudeIsland.app`（LSUIElement，无 Dock 图标），ad-hoc 签名后安装到 `~/Applications/ClaudeIsland.app`；
2. `claude plugin marketplace add ~/Workspaces/SwiftProjects/ClaudeIsland` 注册本地市场 `claude-island-local`；
3. `claude plugin install island-status@claude-island-local` 启用插件。

> 安装后**新开的会话**自动生效；已打开的会话可执行 `/reload-plugins` 或重启 Claude Code。

## 使用

- 正常使用 Claude Code 即可，无需额外操作。会话开始时会自动拉起灵动岛（若未运行）。
- **菜单栏图标**：默认不展示悬浮胶囊，只在菜单栏显示实时状态图标（橙色旋转圈 / 黄色举手 / 绿色圆点，空闲与完成后恢复单色模板应用图标药丸，自动适配深浅色菜单栏）。
- **状态面板**：左键点击菜单栏图标弹出/隐藏状态面板；面板失去焦点（点击其他应用/桌面）、按 Esc 会自动隐藏。
- **右键菜单**：右键点击（或 Control 点击）菜单栏图标可打开功能菜单：显示/隐藏状态面板、重新加载配置、清除已完成会话、退出。
- 斜杠命令（在 Claude Code 中）：

```
/island            # 查看各会话状态
/island open       # 启动灵动岛 App
/island quit       # 退出灵动岛 App
/island clear      # 清空 App 内存中的全部会话状态
/island doctor     # 自检安装
```

- 命令行直接控制：

```bash
bash plugin/scripts/run-ctl.sh status
bash plugin/scripts/run-ctl.sh doctor
```

## 配置

编辑 `~/.claude/island/config.json`（可选，缺失字段使用默认值；修改后在菜单栏点「重新加载配置」或重启 App）：

```json
{
  "autoLaunch": true,
  "hideWhenIdle": false,
  "doneDisplaySeconds": 6,
  "staleMinutes": 120,
  "maxVisibleSessions": 5,
  "screen": "main",
  "menuBarMode": true
}
```

| 字段 | 默认 | 说明 |
| --- | --- | --- |
| `autoLaunch` | `true` | hook 发现 App 未运行时是否自动拉起（hook 侧读取） |
| `hideWhenIdle` | `false` | 是否在状态面板中隐藏空闲会话；默认 `false` 显示空闲会话，`true` 时不列出 |
| `doneDisplaySeconds` | `6` | 任务完成后菜单栏显示绿色圆点的秒数，之后恢复默认应用图标 |
| `staleMinutes` | `120` | 超过该时间无更新的运行中会话视为过期并隐藏 |
| `maxVisibleSessions` | `5` | 展开列表最多显示的会话行数（超出显示“还有 N 个会话…”） |
| `screen` | `"main"` | 显示屏幕：`main` 主屏 / `mouse` 鼠标所在屏 / `builtin` 内建屏 |
| `menuBarMode` | `true` | 状态面板外观：`true` 使用紧凑光晕贴近菜单栏；`false` 使用标准光晕。两种取值下都默认隐藏悬浮胶囊、点击菜单栏图标才弹出面板、失去焦点自动隐藏 |

环境变量（调试用）：

- `CLAUDE_ISLAND_DIR`：覆盖状态目录（默认 `~/.claude/island`），App、hook、ctl 均支持。
- `CLAUDE_ISLAND_DEBUG=1`：hook 把原始事件追加到 `<状态目录>/hook-debug.log`。
- `CLAUDE_ISLAND_FORCE_EXPANDED=1`：App 启动后强制保持展开态（离屏/无鼠标环境验证布局用）。
- `CLAUDE_ISLAND_APP`：覆盖 App 可执行文件路径。

## 状态含义

| status | 界面表现 | 进入条件 | 离开条件 |
| --- | --- | --- | --- |
| `working` | 橙色旋转圈 + 当前活动 + 计时 | UserPromptSubmit、PreToolUse、PostToolUse、PostToolUseFailure、PreCompact、SubagentStart | 等待/完成/结束 |
| `waiting` | 黄色举手 + 等待原因 + 行高亮 | PermissionRequest、Notification(permission_prompt)、PreToolUse(AskUserQuestion/ExitPlanMode) | PostToolUse、新的提示 |
| `done` | 菜单栏绿色圆点；状态面板「任务完成」+ 回复摘要 | Stop | `doneDisplaySeconds` 后恢复默认应用图标 |
| `idle` | 菜单栏显示默认应用图标；状态面板显示灰点「空闲」（`hideWhenIdle: true` 时面板不列出） | SessionStart、Notification(idle_prompt) | 新提示 / 结束 |
| `ended` | 不显示，60 秒后从内存清理 | SessionEnd | — |

工具活动文案示例（App 侧 `EventReducer.describeTool`）：`编辑 App.swift`、`运行命令 · npm test`、`读取 README.md`、`搜索 “TODO”`、`抓取 docs.anthropic.com`、`子代理 · 扫描代码库`、`调用 github · create_issue`、`等待你的回答`、`等待确认计划`。

## 开发与测试

```bash
# Node 单测（hook 转发 / CLI socket 查询 / 自动拉起降级）
node --test plugin/tests/island-hook.test.mjs

# Swift 单测（事件折叠、内存会话表、socket 往返、快照过滤排序、格式、布局）
cd app && swift test

# 离屏渲染全部状态预览图（无需解锁屏幕）
cd app && swift run ClaudeIsland --snapshot ../docs/snapshots

# 校验插件与市场清单
claude plugin validate plugin
claude plugin validate .

# 真实 headless 端到端（使用隔离状态目录，不拉起 App）
CLAUDE_ISLAND_DIR=/tmp/island-e2e CLAUDE_ISLAND_DEBUG=1 \
  claude -p "请只回复 OK" --plugin-dir "$PWD/plugin" --max-turns 2
```

## 打包与发布

```bash
# 仅打包：生成 dist/ClaudeIsland-<版本>.dmg 与同名 .sha256
VERSION=0.1.0 bash scripts/build-dmg.sh

# 一键发布到 GitHub Release（工作区需干净，需已登录 gh）
bash scripts/release.sh 0.1.0
```

`release.sh` 会构建并校验 DMG，打 `v<版本>` tag，推送当前分支与 tag，然后创建 GitHub Release 并上传 DMG 与校验和；若存在 `docs/releases/v<版本>.md` 则作为发布说明，否则由 GitHub 自动生成。

## 已知限制

- macOS 没有面向第三方 App 的公开「灵动岛 / Live Activity」API，本项目用无边框 `NSPanel` 在屏幕顶部居中自绘；在使用硬件刘海的 MacBook 上，胶囊会与刘海区域重叠（可用 `screen` 配置换屏显示）。
- macOS 没有给第三方 App 预留屏幕空间的公开 API，因此常驻界面只放在系统菜单栏；点击菜单栏图标弹出的状态面板是临时浮层，失去焦点 / 按 Esc / 再次点击图标即隐藏。
- 模型徽章依赖事件里的 `model` 字段：实测 `PreToolUse`/`Stop` 会携带，因此首轮思考阶段可能短暂没有模型徽章，首个工具调用后即出现。
- 只统计 hook 暴露的信息；后台 Bash 任务只在 `Stop` 事件里出现 `background_tasks`，当前不单独展示。
- 状态面板的弹出依赖真实鼠标点击菜单栏图标；锁屏/无鼠标环境下可通过 `CLAUDE_ISLAND_FORCE_EXPANDED=1` 强制展示面板以验证布局与几何尺寸。
- 会话状态只存在于 App 内存：App 重启或退出后状态清空，需要该会话的下一次 hook 事件才会重新出现（hook 在收到事件时若发现 App 未运行会自动拉起并重试投递）；`autoLaunch: false` 且 App 未运行时事件会被静默丢弃。
- 仅在 macOS 27.2.1（Apple Silicon）与 Claude Code 2.1.352 上实测；更低版本请以 `swift test` / `node --test` 与 `claude plugin validate` 为准。

