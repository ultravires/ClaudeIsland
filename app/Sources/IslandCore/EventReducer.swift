import Foundation

/// 把 Claude Code hook 事件折叠进会话状态。
///
/// 状态只保存在 App 内存中：hook 进程每次都是全新的短命进程，只负责把原始事件
/// 通过 Unix socket 发过来，所有状态机逻辑集中在这里，避免 JS / Swift 两边各写一份。
public enum EventReducer {
    public static let recentLimit = 6

    /// 已知的生命周期事件；未知事件不会凭空创建会话状态。
    static let knownHooks: Set<String> = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
        "PermissionRequest", "Notification", "Stop", "SubagentStart", "SubagentStop",
        "PreCompact", "SessionEnd",
    ]

    public static func reduce(
        existing: SessionState?,
        event: [String: Any],
        claudePid: Int? = nil,
        now: Date = Date()
    ) -> SessionState? {
        let hook = string(event["hook_event_name"]) ?? ""
        let sessionId = string(event["session_id"]) ?? existing?.sessionId ?? ""
        guard !sessionId.isEmpty else { return nil }

        if existing == nil && !knownHooks.contains(hook) { return nil }

        let nowMs = now.islandMs
        var state = existing ?? SessionState(
            version: 1,
            sessionId: sessionId,
            status: .idle,
            since: nowMs,
            startedAt: nowMs,
            recent: []
        )

        state.version = 1
        state.sessionId = sessionId
        state.updatedAt = nowMs
        if let cwd = string(event["cwd"]), !cwd.isEmpty {
            state.cwd = cwd
            let name = baseName(cwd)
            state.project = name.isEmpty ? (state.project ?? "") : name
        }
        if let transcriptPath = string(event["transcript_path"]), !transcriptPath.isEmpty {
            state.transcriptPath = transcriptPath
        }
        if let mode = string(event["permission_mode"]), !mode.isEmpty {
            state.permissionMode = mode
        }
        // 实测 Claude Code 2.1.x：SessionStart 不带 model，Stop 才带；任意事件里出现都记录。
        if let model = string(event["model"]), !model.isEmpty {
            state.model = model
        }
        if let claudePid, claudePid > 0 {
            state.pid = claudePid
        }

        switch hook {
        case "SessionStart":
            let source = nonEmpty(string(event["source"])) ?? "startup"
            if source == "compact" {
                // 压缩后仍是同一个进行中的任务，保留运行状态。
                if nonEmpty(state.activity) == nil { state.activity = "处理中…" }
                break
            }
            if state.startedAt == nil { state.startedAt = nowMs }
            state.status = .idle
            state.activity = source == "resume" ? "会话已恢复" : "会话已就绪"
            resetTurn(&state, nowMs: nowMs)
            if let claudePid { state.pid = claudePid } else { state.pid = nil }

        case "UserPromptSubmit":
            state.status = .working
            resetTurn(&state, nowMs: nowMs)
            state.prompt = truncate(string(event["prompt"]), 90)
            state.activity = "思考中…"
            state.turnCount = (state.turnCount ?? 0) + 1

        case "PreToolUse":
            let tool = string(event["tool_name"]) ?? ""
            let input = dictionary(event["tool_input"])
            let waiting = tool == "AskUserQuestion" || tool == "ExitPlanMode"
            state.status = waiting ? .waiting : .working
            state.tool = tool.isEmpty ? nil : tool
            let detailSource = nonEmpty(string(input["description"]))
                ?? nonEmpty(string(input["command"]))
                ?? nonEmpty(string(input["file_path"]))
                ?? nonEmpty(string(input["url"]))
                ?? nonEmpty(string(input["pattern"]))
                ?? ""
            let detail = truncate(detailSource, 80)
            state.toolDetail = detail.isEmpty ? nil : detail
            let activity = describeTool(tool, input: input)
            state.toolActivity = activity
            state.activity = activity
            state.notice = nil
            state.since = nowMs

        case "PostToolUse":
            let label = nonEmpty(state.toolActivity) ?? describeTool(string(event["tool_name"]) ?? "", input: dictionary(event["tool_input"]))
            pushRecent(&state, entry: RecentActivity(ts: nowMs, text: truncate(label, 60), ok: true))
            state.tool = nil
            state.toolDetail = nil
            state.toolActivity = nil
            state.notice = nil
            if state.status != .working { state.status = .working }
            state.activity = "思考中…"
            state.since = nowMs

        case "PostToolUseFailure":
            let label = nonEmpty(state.toolActivity) ?? describeTool(string(event["tool_name"]) ?? "", input: dictionary(event["tool_input"]))
            pushRecent(&state, entry: RecentActivity(ts: nowMs, text: truncate(label, 60), ok: false))
            state.tool = nil
            state.toolDetail = nil
            state.toolActivity = nil
            state.status = .working
            state.activity = "工具执行异常，继续处理…"
            state.since = nowMs

        case "PermissionRequest":
            let tool = nonEmpty(string(event["tool_name"])) ?? state.tool ?? ""
            state.status = .waiting
            state.tool = tool.isEmpty ? nil : tool
            state.activity = tool.isEmpty ? "等待授权" : "等待授权 · \(compactToolName(tool))"
            state.notice = nil
            state.since = nowMs

        case "Notification":
            let type = string(event["notification_type"]) ?? ""
            let message = truncate(string(event["message"]), 70)
            if type == "permission_prompt" {
                state.status = .waiting
                state.activity = "等待授权"
                state.since = nowMs
            } else if type == "idle_prompt" {
                state.status = .idle
                state.activity = "等待你的输入"
                state.tool = nil
                state.toolActivity = nil
                state.since = nowMs
            } else if type == "elicitation_dialog" {
                state.status = .waiting
                state.activity = "等待你的选择"
                state.since = nowMs
            } else if !message.isEmpty {
                // 其它通知（如 auth_success）不改变运行状态，只做提示。
                state.notice = message
            }

        case "Stop":
            state.status = .done
            state.activity = "任务完成"
            state.tool = nil
            state.toolDetail = nil
            state.toolActivity = nil
            state.notice = nil
            state.subagents = 0
            state.finishedAt = nowMs
            state.since = nowMs
            if let message = nonEmpty(string(event["last_assistant_message"])) {
                state.lastMessage = truncate(stripMarkdown(message), 140)
            }

        case "SubagentStart":
            state.subagents = max(0, state.subagents ?? 0) + 1
            if let agentType = nonEmpty(string(event["agent_type"])) {
                state.lastSubagent = truncate(agentType, 28)
            }
            if state.status == .idle || state.status == .done {
                state.status = .working
                state.activity = "子代理处理中…"
                state.finishedAt = nil
                state.since = nowMs
            }

        case "SubagentStop":
            state.subagents = max(0, (state.subagents ?? 0) - 1)

        case "PreCompact":
            let manual = string(event["trigger"]) == "manual"
            state.activity = manual ? "手动压缩上下文…" : "自动压缩上下文…"
            if state.status == .idle { state.status = .working }
            state.since = nowMs

        case "SessionEnd":
            state.status = .ended
            state.reason = string(event["reason"]) ?? ""
            state.tool = nil
            state.toolActivity = nil
            state.subagents = 0
            state.since = nowMs

        default:
            // 未知事件：保留已有状态，仅刷新 updatedAt。
            break
        }

        return state
    }

    // MARK: - 工具描述

    /// 工具名 → 适合放在灵动岛里的一行中文活动描述
    public static func describeTool(_ toolName: String, input: [String: Any] = [:]) -> String {
        let name = toolName
        let file: (String?) -> String = { path in
            let base = baseName(path ?? "")
            return base.isEmpty ? "文件" : base
        }

        if name == "AskUserQuestion" { return "等待你的回答" }
        if name == "ExitPlanMode" { return "等待确认计划" }
        if name == "EnterPlanMode" { return "进入计划模式" }

        switch name {
        case "Bash":
            if let hint = nonEmpty(string(input["description"])) ?? nonEmpty(firstLine(string(input["command"]))) {
                return "运行命令 · \(truncate(hint, 34))"
            }
            return "运行命令"
        case "BashOutput", "KillShell":
            return "查看后台任务"
        case "Read":
            return "读取 \(file(string(input["file_path"])))"
        case "Edit", "MultiEdit":
            return "编辑 \(file(string(input["file_path"])))"
        case "Write":
            return "写入 \(file(string(input["file_path"])))"
        case "NotebookEdit":
            return "编辑 \(file(string(input["notebook_path"])))"
        case "Grep":
            if let pattern = nonEmpty(string(input["pattern"])) {
                return "搜索 “\(truncate(pattern, 24))”"
            }
            return "搜索代码"
        case "Glob":
            if let pattern = nonEmpty(string(input["pattern"])) {
                return "查找 \(truncate(pattern, 26))"
            }
            return "查找文件"
        case "LS":
            return "查看目录 \(file(string(input["path"]) ?? "."))"
        case "WebFetch":
            return "抓取 \(hostOf(string(input["url"]) ?? ""))"
        case "WebSearch":
            if let query = nonEmpty(string(input["query"])) {
                return "联网搜索 “\(truncate(query, 24))”"
            }
            return "联网搜索"
        case "Task", "Agent":
            if let d = nonEmpty(string(input["description"])) ?? nonEmpty(string(input["subagent_type"])) {
                return "子代理 · \(truncate(d, 28))"
            }
            return "运行子代理"
        case "TodoWrite":
            return "更新任务清单"
        case "Skill":
            if let skill = nonEmpty(string(input["skill"])) {
                return "加载技能 \(truncate(skill, 24))"
            }
            return "加载技能"
        case "TaskOutput":
            return "查看任务输出"
        case "TaskStop":
            return "停止后台任务"
        default:
            break
        }

        if name.hasPrefix("mcp__") {
            let parts = splitDoubleUnderscore(name)
            let joined = parts.dropFirst().joined(separator: " · ")
            let label = joined.isEmpty ? (parts.first ?? "") : joined
            return "调用 \(truncate(label, 32))"
        }
        return name.isEmpty ? "处理中" : "调用 \(truncate(name, 28))"
    }

    // MARK: - 文本工具

    public static func compactToolName(_ toolName: String) -> String {
        let name = toolName
        if name.hasPrefix("mcp__") {
            let parts = splitDoubleUnderscore(name)
            return truncate(parts.last ?? name, 22)
        }
        return truncate(name, 22)
    }

    private static func splitDoubleUnderscore(_ name: String) -> [String] {
        name.components(separatedBy: "__").filter { !$0.isEmpty }
    }

    public static func truncate(_ value: String?, _ limit: Int) -> String {
        let collapsed = (value ?? "")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(collapsed)
        if chars.count <= limit { return collapsed }
        return String(chars.prefix(Swift.max(0, limit - 1))) + "…"
    }

    static func stripMarkdown(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "```[\\s\\S]*?```", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "[`*_#>]+", with: " ", options: .regularExpression)
        return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func baseName(_ path: String) -> String {
        var s = path
        while s.hasSuffix("/") { s.removeLast() }
        if s.isEmpty { return "" }
        if let slash = s.lastIndex(of: "/") {
            return String(s[s.index(after: slash)...])
        }
        return s
    }

    static func hostOf(_ url: String) -> String {
        if let parsed = URL(string: url), parsed.scheme != nil, let host = parsed.host, !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return truncate(url, 24)
    }

    // MARK: - 内部辅助

    private static func resetTurn(_ state: inout SessionState, nowMs: Double) {
        state.turnStartedAt = nowMs
        state.finishedAt = nil
        state.lastMessage = nil
        state.notice = nil
        state.tool = nil
        state.toolDetail = nil
        state.toolActivity = nil
        state.recent = []
        state.subagents = 0
        state.since = nowMs
    }

    private static func pushRecent(_ state: inout SessionState, entry: RecentActivity) {
        var list = state.recent ?? []
        list.append(entry)
        if list.count > recentLimit { list = Array(list.suffix(recentLimit)) }
        state.recent = list
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private static func dictionary(_ value: Any?) -> [String: Any] {
        value as? [String: Any] ?? [:]
    }

    private static func firstLine(_ value: String?) -> String? {
        guard let value else { return nil }
        return value.split(whereSeparator: \.isNewline).first.map(String.init)
    }
}
