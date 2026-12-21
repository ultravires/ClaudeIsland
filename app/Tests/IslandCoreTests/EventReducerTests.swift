import XCTest
import IslandCore

final class EventReducerTests: XCTestCase {
    private let base: [String: Any] = [
        "session_id": "sess-1",
        "cwd": "/Users/me/proj/demo-project",
        "transcript_path": "/tmp/t.jsonl",
        "permission_mode": "default",
    ]

    private func ev(_ hook: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        var event = base
        event["hook_event_name"] = hook
        for (k, v) in extra { event[k] = v }
        return event
    }

    private func run(_ events: [[String: Any]], start: Double = 1_000_000) -> SessionState? {
        var state: SessionState?
        var t = start
        for event in events {
            t += 1000
            state = EventReducer.reduce(existing: state, event: event, now: Date(timeIntervalSince1970: t / 1000))
        }
        return state
    }

    func testCompleteTurn() {
        let state = run([
            ev("SessionStart", ["source": "startup", "model": "claude-opus-5-5"]),
            ev("UserPromptSubmit", ["prompt": "帮我修复登录页的 bug"]),
            ev("PreToolUse", ["tool_name": "Read", "tool_input": ["file_path": "/a/b/LoginView.swift"], "tool_use_id": "t1"]),
            ev("PostToolUse", ["tool_name": "Read", "tool_input": ["file_path": "/a/b/LoginView.swift"], "tool_use_id": "t1"]),
            ev("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": "npm test", "description": "运行测试"], "tool_use_id": "t2"]),
            ev("PostToolUse", ["tool_name": "Bash", "tool_input": ["command": "npm test"], "tool_use_id": "t2"]),
            ev("Stop", ["last_assistant_message": "已修复 **登录页** 的 `redirect` 问题。"]),
        ])!

        XCTAssertEqual(state.sessionId, "sess-1")
        XCTAssertEqual(state.project, "demo-project")
        XCTAssertEqual(state.model, "claude-opus-5-5")
        XCTAssertEqual(state.status, .done)
        XCTAssertEqual(state.activity, "任务完成")
        XCTAssertEqual(state.turnCount, 1)
        XCTAssertEqual(state.prompt, "帮我修复登录页的 bug")
        XCTAssertEqual(state.lastMessage, "已修复 登录页 的 redirect 问题。")
        XCTAssertNil(state.tool)
        XCTAssertEqual(state.recent?.count, 2)
        XCTAssertEqual(state.recent?[0].text, "读取 LoginView.swift")
        XCTAssertEqual(state.recent?[1].text, "运行命令 · 运行测试")
        XCTAssertGreaterThan(state.finishedAt ?? 0, state.turnStartedAt ?? 0)
    }

    func testToolInProgressAndBackToThinking() {
        var state = run([
            ev("SessionStart", ["source": "startup"]),
            ev("UserPromptSubmit", ["prompt": "x"]),
            ev("PreToolUse", ["tool_name": "Edit", "tool_input": ["file_path": "/pkg/Sources/App.swift"]]),
        ])!
        XCTAssertEqual(state.status, .working)
        XCTAssertEqual(state.activity, "编辑 App.swift")
        XCTAssertEqual(state.tool, "Edit")

        state = EventReducer.reduce(
            existing: state,
            event: ev("PostToolUse", ["tool_name": "Edit"]),
            now: Date(timeIntervalSince1970: ((state.updatedAt ?? 0) + 1000) / 1000)
        )!
        XCTAssertEqual(state.activity, "思考中…")
        XCTAssertNil(state.tool)
    }

    func testWaitingStates() {
        var state = run([
            ev("SessionStart", ["source": "startup"]),
            ev("UserPromptSubmit", ["prompt": "x"]),
            ev("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": [String: Any]()]),
        ])!
        XCTAssertEqual(state.status, .waiting)
        XCTAssertEqual(state.activity, "等待你的回答")

        state = EventReducer.reduce(existing: state, event: ev("PostToolUse", ["tool_name": "AskUserQuestion"]), now: Date(timeIntervalSince1970: 2_000_000))!
        XCTAssertEqual(state.status, .working)

        state = EventReducer.reduce(
            existing: state,
            event: ev("PermissionRequest", ["tool_name": "mcp__github__create_pull_request"]),
            now: Date(timeIntervalSince1970: 2_001_000)
        )!
        XCTAssertEqual(state.status, .waiting)
        XCTAssertEqual(state.activity, "等待授权 · create_pull_request")

        state = EventReducer.reduce(
            existing: state,
            event: ev("Notification", [
                "notification_type": "permission_prompt",
                "message": "Claude needs your permission to use Bash",
            ]),
            now: Date(timeIntervalSince1970: 2_002_000)
        )!
        XCTAssertEqual(state.status, .waiting)
        XCTAssertEqual(state.activity, "等待授权")
    }

    func testIdlePromptAndNotice() {
        var state = run([
            ev("SessionStart", ["source": "startup"]),
            ev("UserPromptSubmit", ["prompt": "x"]),
            ev("Stop", ["last_assistant_message": "done"]),
        ])!
        state = EventReducer.reduce(
            existing: state,
            event: ev("Notification", ["notification_type": "auth_success", "message": "登录成功"]),
            now: Date(timeIntervalSince1970: 2_000_000)
        )!
        XCTAssertEqual(state.status, .done) // 普通通知不改状态
        XCTAssertEqual(state.notice, "登录成功")

        state = EventReducer.reduce(
            existing: state,
            event: ev("Notification", ["notification_type": "idle_prompt", "message": "Claude is waiting for your input"]),
            now: Date(timeIntervalSince1970: 2_001_000)
        )!
        XCTAssertEqual(state.status, .idle)
        XCTAssertEqual(state.activity, "等待你的输入")
    }

    func testSubagentsAndPreCompact() {
        var state = run([
            ev("SessionStart", ["source": "startup"]),
            ev("UserPromptSubmit", ["prompt": "x"]),
            ev("SubagentStart", ["agent_id": "a1", "agent_type": "Explore"]),
            ev("SubagentStart", ["agent_id": "a2", "agent_type": "Plan"]),
        ])!
        XCTAssertEqual(state.subagents, 2)
        XCTAssertEqual(state.lastSubagent, "Plan")

        state = EventReducer.reduce(existing: state, event: ev("SubagentStop", ["agent_id": "a1"]), now: Date(timeIntervalSince1970: 2_000_000))!
        XCTAssertEqual(state.subagents, 1)

        state = EventReducer.reduce(existing: state, event: ev("PreCompact", ["trigger": "auto"]), now: Date(timeIntervalSince1970: 2_001_000))!
        XCTAssertEqual(state.activity, "自动压缩上下文…")
        XCTAssertEqual(state.status, .working)

        state = EventReducer.reduce(existing: state, event: ev("SessionStart", ["source": "compact"]), now: Date(timeIntervalSince1970: 2_002_000))!
        XCTAssertEqual(state.status, .working) // 压缩后的 SessionStart 不重置任务
    }

    func testPostToolUseFailureKeepsRunning() {
        let state = run([
            ev("SessionStart", ["source": "startup"]),
            ev("UserPromptSubmit", ["prompt": "x"]),
            ev("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": "false"]]),
            ev("PostToolUseFailure", ["tool_name": "Bash", "error": "exit 1"]),
        ])!
        XCTAssertEqual(state.status, .working)
        XCTAssertEqual(state.recent?.last?.ok, false)
        XCTAssertTrue(state.activity?.contains("异常") ?? false)
    }

    func testSessionEndAndUnknownEvent() {
        let state = run([
            ev("SessionStart", ["source": "startup"]),
            ev("UserPromptSubmit", ["prompt": "x"]),
            ev("SessionEnd", ["reason": "exit"]),
        ])!
        XCTAssertEqual(state.status, .ended)
        XCTAssertEqual(state.reason, "exit")
        XCTAssertNil(EventReducer.reduce(existing: nil, event: ev("SomeUnknownEvent"), now: Date()))
    }

    func testKnownEventWithoutExistingStateBootstrapsSession() {
        // App 重启后内存状态清空，下一次任意已知事件都应能重新建立会话。
        let state = EventReducer.reduce(
            existing: nil,
            event: ev("PreToolUse", ["tool_name": "Read", "tool_input": ["file_path": "/a/README.md"]]),
            claudePid: 4242,
            now: Date(timeIntervalSince1970: 2_000_000)
        )
        XCTAssertEqual(state?.status, .working)
        XCTAssertEqual(state?.activity, "读取 README.md")
        XCTAssertEqual(state?.pid, 4242)
        XCTAssertEqual(state?.project, "demo-project")
    }

    func testToolDescriptions() {
        XCTAssertEqual(EventReducer.describeTool("Grep", input: ["pattern": "TODO"]), "搜索 “TODO”")
        XCTAssertEqual(EventReducer.describeTool("WebFetch", input: ["url": "https://docs.anthropic.com/x"]), "抓取 docs.anthropic.com")
        XCTAssertEqual(
            EventReducer.describeTool("Task", input: ["description": "扫描代码库", "subagent_type": "Explore"]),
            "子代理 · 扫描代码库"
        )
        XCTAssertEqual(EventReducer.describeTool("mcp__github__create_issue"), "调用 github · create_issue")
        XCTAssertEqual(EventReducer.describeTool("WeirdTool"), "调用 WeirdTool")
    }

    func testTruncateKeepsGraphemeClustersAndCollapsesWhitespace() {
        XCTAssertEqual(EventReducer.truncate("a\nb  c", 10), "a b c")
        XCTAssertEqual(Array(EventReducer.truncate(String(repeating: "😀", count: 20), 5)).count, 5)
        XCTAssertTrue(EventReducer.truncate("hello world", 8).hasSuffix("…"))
    }
}

final class SessionRegistryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ hook: String, extra: [String: Any] = [:]) -> [String: Any] {
        var e: [String: Any] = ["session_id": "sess-1", "cwd": "/tmp/demo", "hook_event_name": hook]
        for (k, v) in extra { e[k] = v }
        return e
    }

    func testApplyAndClearFinishedKeepsActiveSessions() {
        let registry = SessionRegistry()
        registry.apply(event: event("UserPromptSubmit", extra: ["prompt": "做任务"]), now: now)
        registry.apply(event: event("SessionStart", extra: ["session_id": "s2"]), now: now)
        registry.apply(event: event("Stop", extra: ["session_id": "s3"]), now: now)
        XCTAssertEqual(Set(registry.all().map(\.sessionId)), ["sess-1", "s2", "s3"])

        let cleared = registry.clearFinished()
        XCTAssertEqual(cleared, 2)
        XCTAssertEqual(registry.all().map(\.sessionId), ["sess-1"])
        XCTAssertEqual(registry.all().first?.status, .working)
    }

    func testClearAllRemovesEverything() {
        let registry = SessionRegistry()
        registry.apply(event: event("UserPromptSubmit", extra: ["prompt": "x"]), now: now)
        XCTAssertEqual(registry.clearAll(), 1)
        XCTAssertTrue(registry.all().isEmpty)
    }

    func testPruneRespectsRetentionDurations() {
        let registry = SessionRegistry()
        registry.apply(event: event("SessionStart"), now: now.addingTimeInterval(-120))
        registry.apply(event: event("UserPromptSubmit", extra: ["session_id": "s2"]), now: now.addingTimeInterval(-120))
        registry.apply(event: event("SessionEnd", extra: ["session_id": "s2", "reason": "exit"]), now: now.addingTimeInterval(-120))

        registry.apply(event: event("UserPromptSubmit", extra: ["session_id": "s3"]), now: now.addingTimeInterval(-60))
        registry.apply(event: event("Stop", extra: ["session_id": "s3"]), now: now.addingTimeInterval(-60))

        registry.prune(now: now)
        // ended 超过 60s 被清理；done 60s < 24h 保留；idle/working 保留。
        XCTAssertEqual(Set(registry.all().map(\.sessionId)), ["sess-1", "s3"])
    }
}

final class IslandSocketTests: XCTestCase {
    func testServerRoundTripAndSocketCleanup() async throws {
        let path = "/tmp/island-sock-\(UUID().uuidString.prefix(8)).sock"
        let url = URL(fileURLWithPath: path)
        let server = IslandSocketServer(socketURL: url) { line in
            let request = UnixSocket.parseJSONObject(line)
            let type = (request?["type"] as? String) ?? "?"
            let data = try! JSONSerialization.data(withJSONObject: ["ok": true, "type": type])
            return data + Data([0x0A])
        }
        try server.start()
        defer { server.stop() }

        let response = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let reply = UnixSocketClient.request(["type": "ping"], to: url, timeout: 2)
                continuation.resume(returning: reply)
            }
        }
        XCTAssertEqual(response?["ok"] as? Bool, true)
        XCTAssertEqual(response?["type"] as? String, "ping")

        // 客户端连上后延迟发送：确保服务端阻塞等待请求行（accept 继承 O_NONBLOCK 的回归测试）。
        let delayed = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let data = UnixSocketClient.sendRaw(
                    Data("{\"type\":\"ping\"}\n".utf8), path: path, timeout: 2, delayBeforeWrite: 0.15
                )
                let reply = data.flatMap { UnixSocket.parseJSONObject($0) }
                continuation.resume(returning: reply)
            }
        }
        XCTAssertEqual(delayed?["ok"] as? Bool, true)

        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }
}
