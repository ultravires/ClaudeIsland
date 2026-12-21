import XCTest
import IslandCore

final class IslandCoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(
        id: String = "s",
        status: IslandStatus,
        updatedAgo: TimeInterval = 2,
        turnAgo: TimeInterval = 10,
        finishedAgo: TimeInterval? = nil,
        pid: Int? = nil,
        prompt: String? = "做一个任务",
        lastMessage: String? = nil,
        activity: String? = "处理中…",
        project: String = "demo",
        model: String? = "claude-opus-5-5"
    ) -> SessionState {
        SessionState(
            sessionId: id,
            cwd: "/tmp/\(project)",
            project: project,
            model: model,
            status: status,
            activity: activity,
            prompt: prompt,
            since: now.addingTimeInterval(-turnAgo).islandMs,
            turnStartedAt: now.addingTimeInterval(-turnAgo).islandMs,
            startedAt: now.addingTimeInterval(-turnAgo - 5).islandMs,
            updatedAt: now.addingTimeInterval(-updatedAgo).islandMs,
            finishedAt: finishedAgo.map { now.addingTimeInterval(-$0).islandMs },
            pid: pid,
            lastMessage: lastMessage
        )
    }

    // MARK: SnapshotBuilder

    func testWorkingAndWaitingAreVisibleAndWaitingSortsFirst() {
        let working = session(id: "w", status: .working, turnAgo: 5)
        let waiting = session(id: "q", status: .waiting, turnAgo: 30, activity: "等待授权 · Bash")
        let snap = SnapshotBuilder.build(
            sessions: [working, waiting], now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(snap.sessions.map(\.sessionId), ["q", "w"])
        XCTAssertEqual(snap.waitingCount, 1)
        XCTAssertEqual(snap.runningCount, 1)
        XCTAssertTrue(snap.hasActive)
        XCTAssertEqual(snap.overflow, 0)
    }

    func testWorkingSessionsKeepStartOrderForStableLayout() {
        let older = session(id: "old", status: .working, turnAgo: 120)
        let newer = session(id: "new", status: .working, turnAgo: 5)
        let snap = SnapshotBuilder.build(
            sessions: [newer, older], now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(snap.sessions.map(\.sessionId), ["old", "new"])
    }

    func testDoneHiddenAfterDisplayWindow() {
        let recent = session(id: "r", status: .done, finishedAgo: 2)
        let stale = session(id: "s", status: .done, finishedAgo: 9)
        let snap = SnapshotBuilder.build(
            sessions: [recent, stale], now: now,
            config: IslandConfig(doneDisplaySeconds: 6), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(snap.sessions.map(\.sessionId), ["r"])
        XCTAssertEqual(snap.doneCount, 1)
    }

    func testIdleHiddenByDefaultAndShownWhenConfigured() {
        let idle = session(id: "i", status: .idle, activity: "等待你的输入")
        let hidden = SnapshotBuilder.build(
            sessions: [idle], now: now, config: IslandConfig(hideWhenIdle: true), isProcessAlive: { _ in true }
        )
        XCTAssertTrue(hidden.isEmpty)

        let shown = SnapshotBuilder.build(
            sessions: [idle], now: now, config: IslandConfig(hideWhenIdle: false), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(shown.sessions.count, 1)
        XCTAssertEqual(shown.idleCount, 1)
    }

    func testEndedAndUnknownAreDropped() {
        let ended = session(id: "e", status: .ended)
        let unknown = session(id: "u", status: .unknown)
        let snap = SnapshotBuilder.build(
            sessions: [ended, unknown], now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        XCTAssertTrue(snap.isEmpty)
    }

    func testDeadClaudeProcessIsDropped() {
        let alive = session(id: "a", status: .working, pid: 111)
        let dead = session(id: "d", status: .working, pid: 222)
        let snap = SnapshotBuilder.build(
            sessions: [alive, dead], now: now, config: IslandConfig(), isProcessAlive: { $0 == 111 }
        )
        XCTAssertEqual(snap.sessions.map(\.sessionId), ["a"])
    }

    func testStaleWorkingSessionDropped() {
        let fresh = session(id: "f", status: .working, updatedAgo: 60)
        let stale = session(id: "s", status: .working, updatedAgo: 3 * 3600)
        let snap = SnapshotBuilder.build(
            sessions: [fresh, stale], now: now,
            config: IslandConfig(staleMinutes: 120), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(snap.sessions.map(\.sessionId), ["f"])
    }

    func testCapAndOverflow() {
        let sessions = (0..<7).map { session(id: "s\($0)", status: .working, turnAgo: TimeInterval(100 - $0)) }
        let snap = SnapshotBuilder.build(
            sessions: sessions, now: now, config: IslandConfig(maxVisibleSessions: 5), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(snap.sessions.count, 5)
        XCTAssertEqual(snap.totalCount, 7)
        XCTAssertEqual(snap.overflow, 2)
        XCTAssertEqual(snap.runningCount, 7)
    }

    // MARK: Formatting

    func testShortModelName() {
        XCTAssertEqual(IslandFormat.shortModel("claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(IslandFormat.shortModel("claude-sonnet-4-6"), "Sonnet 4.6")
        XCTAssertEqual(IslandFormat.shortModel("anthropic/claude-haiku-5-5[1m]"), "Haiku 5.5")
        XCTAssertEqual(IslandFormat.shortModel("claude-fable-5-2"), "Fable 5.2")
        XCTAssertEqual(IslandFormat.shortModel("glm-5.3"), "glm-5.3")
        XCTAssertNil(IslandFormat.shortModel(nil))
        XCTAssertNil(IslandFormat.shortModel("  "))
    }

    func testElapsedFormatting() {
        XCTAssertEqual(IslandFormat.elapsed(0), "0s")
        XCTAssertEqual(IslandFormat.elapsed(59.9), "59s")
        XCTAssertEqual(IslandFormat.elapsed(60), "1m00s")
        XCTAssertEqual(IslandFormat.elapsed(185), "3m05s")
        XCTAssertEqual(IslandFormat.elapsed(3720), "1h02m")
    }

    // MARK: Layout

    func testCollapsedLayoutSizes() {
        let single = SnapshotBuilder.build(
            sessions: [session(status: .working)], now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(IslandLayout.pillSize(snapshot: single, expanded: false),
                       CGSize(width: IslandLayout.collapsedSingleWidth, height: IslandLayout.collapsedHeight))

        let multi = SnapshotBuilder.build(
            sessions: [session(id: "a", status: .working), session(id: "b", status: .working)],
            now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(IslandLayout.pillSize(snapshot: multi, expanded: false),
                       CGSize(width: IslandLayout.collapsedMultiWidth, height: IslandLayout.collapsedHeight))

        let idle = IslandSnapshot.empty
        XCTAssertEqual(IslandLayout.pillSize(snapshot: idle, expanded: false),
                       CGSize(width: IslandLayout.collapsedIdleWidth, height: IslandLayout.idleHeight))
    }

    func testIconStageIsSmallestAndRespectsMenuBarChrome() {
        let snap = SnapshotBuilder.build(
            sessions: [session(status: .working), session(id: "b", status: .waiting)],
            now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        let icon = IslandLayout.pillSize(snapshot: snap, stage: .icon)
        let capsule = IslandLayout.pillSize(snapshot: snap, stage: .capsule)
        let detail = IslandLayout.pillSize(snapshot: snap, stage: .detail)
        XCTAssertLessThan(icon.width, capsule.width)
        XCTAssertLessThan(icon.height, capsule.height)
        XCTAssertLessThan(capsule.width, detail.width)
        XCTAssertLessThan(capsule.height, detail.height)

        let idleIcon = IslandLayout.pillSize(snapshot: .empty, stage: .icon)
        XCTAssertEqual(idleIcon, IslandLayout.iconSize(chrome: .standard))

        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for menuBarHeight in [CGFloat(24), 30, 37] {
            let chrome = IslandChrome.menuBar(menuBarHeight: menuBarHeight)
            let size = IslandLayout.windowSize(snapshot: snap, stage: .icon, chrome: chrome)
            let origin = IslandLayout.windowOrigin(windowSize: size, screenFrame: screen)
            XCTAssertGreaterThanOrEqual(origin.y, screen.maxY - menuBarHeight - 0.001)
            XCTAssertLessThanOrEqual(origin.y + size.height, screen.maxY)
        }
    }

    func testExpandedHeightAccountsForPromptLine() {
        let withPrompt = session(id: "a", status: .working, prompt: "任务")
        let withoutPrompt = session(id: "b", status: .working, prompt: nil)
        let snap = SnapshotBuilder.build(
            sessions: [withPrompt, withoutPrompt], now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        let size = IslandLayout.pillSize(snapshot: snap, expanded: true)
        let expected = IslandLayout.expandedTopPadding + IslandLayout.expandedHeaderHeight
            + IslandLayout.expandedDividerBlock
            + IslandLayout.rowHeight(withPrompt) + IslandLayout.expandedRowSpacing + IslandLayout.rowHeight(withoutPrompt)
            + IslandLayout.expandedBottomPadding
        XCTAssertEqual(size.width, IslandLayout.expandedWidth)
        XCTAssertEqual(size.height, expected, accuracy: 0.001)
        XCTAssertEqual(IslandLayout.rowHeight(withPrompt), IslandLayout.expandedRowBaseHeight + IslandLayout.expandedRowPromptExtra)
        XCTAssertEqual(IslandLayout.rowHeight(withoutPrompt), IslandLayout.expandedRowBaseHeight)
    }

    func testEmptyExpandedPanelHeightIncludesPlaceholder() {
        let size = IslandLayout.pillSize(snapshot: .empty, expanded: true)
        XCTAssertEqual(size.width, IslandLayout.expandedWidth)
        let expected = IslandLayout.expandedTopPadding + IslandLayout.expandedHeaderHeight
            + IslandLayout.expandedDividerBlock
            + IslandLayout.expandedEmptyHeight
            + IslandLayout.expandedBottomPadding
        XCTAssertEqual(size.height, expected, accuracy: 0.001)
    }

    func testWindowOriginCentersAtTopOfScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let size = CGSize(width: 384, height: 70)
        let origin = IslandLayout.windowOrigin(windowSize: size, screenFrame: screen)
        XCTAssertEqual(origin.x, 1920.0 / 2 - 192, accuracy: 0.001)
        XCTAssertEqual(origin.y, 1080 - 70 - IslandLayout.windowTopMargin, accuracy: 0.001)
        let below = IslandLayout.windowOrigin(windowSize: size, screenFrame: screen, topOffset: 28)
        XCTAssertEqual(below.y, 1080 - 70 - IslandLayout.windowTopMargin - 28, accuracy: 0.001)
    }

    func testMenuBarChromeCollapsedWindowStaysInsideMenuBar() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let snap = SnapshotBuilder.build(
            sessions: [session(status: .working), session(id: "b", status: .waiting)],
            now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        for menuBarHeight in [CGFloat(24), 30, 37] {
            let chrome = IslandChrome.menuBar(menuBarHeight: menuBarHeight)
            let size = IslandLayout.windowSize(snapshot: snap, expanded: false, chrome: chrome)
            let origin = IslandLayout.windowOrigin(windowSize: size, screenFrame: screen)
            // 窗口（含光晕）底边不得低于菜单栏底边，避免遮挡应用窗口内容。
            XCTAssertGreaterThanOrEqual(origin.y, screen.maxY - menuBarHeight - 0.001)
            XCTAssertLessThanOrEqual(origin.y + size.height, screen.maxY)
            XCTAssertGreaterThan(chrome.collapsedHeight, 0)
        }
        XCTAssertEqual(IslandChrome.menuBar(menuBarHeight: 30).collapsedHeight, 24)
    }

    func testMenuBarModeDefaultsOnAndCanBeDisabled() throws {
        XCTAssertTrue(IslandConfig().menuBarMode)
        let defaults = try JSONDecoder().decode(IslandConfig.self, from: Data("{}".utf8))
        XCTAssertTrue(defaults.menuBarMode)
        let off = try JSONDecoder().decode(IslandConfig.self, from: Data(#"{"menuBarMode": false}"#.utf8))
        XCTAssertFalse(off.menuBarMode)
    }

    func testHideWhenIdleDefaultsOffAndIconStageShowsDefaultAppIcon() {
        XCTAssertFalse(IslandConfig().hideWhenIdle)
        let idle = SnapshotBuilder.build(
            sessions: [session(id: "i", status: .idle)],
            now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(idle.idleCount, 1)
        XCTAssertEqual(idle.iconStatus, .idle)
        XCTAssertEqual(IslandLayout.pillSize(snapshot: idle, stage: .icon),
                       IslandLayout.iconSize(chrome: .standard))
    }

    func testIconStatusPriorityAndSymbolSize() {
        let snap = SnapshotBuilder.build(
            sessions: [
                session(id: "d", status: .done, finishedAgo: 2),
                session(id: "w", status: .working),
                session(id: "a", status: .waiting),
            ],
            now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(snap.iconStatus, .waiting)

        let working = SnapshotBuilder.build(
            sessions: [session(id: "w", status: .working), session(id: "d", status: .done, finishedAgo: 2)],
            now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        XCTAssertEqual(working.iconStatus, .working)
        let size = IslandLayout.pillSize(snapshot: working, stage: .icon)
        XCTAssertEqual(size, CGSize(width: IslandLayout.iconHeight, height: IslandLayout.iconHeight))
        XCTAssertEqual(IslandLayout.iconSize(snapshot: .empty, chrome: .standard),
                       IslandLayout.iconSize(chrome: .standard))
    }

    // MARK: Prompt line & elapsed

    func testPromptLinePrefersLastMessageWhenDone() {
        let done = session(status: .done, prompt: "任务", lastMessage: "总结")
        XCTAssertEqual(done.promptLine, "总结")
        let working = session(status: .working, prompt: "任务", lastMessage: "总结")
        XCTAssertEqual(working.promptLine, "任务")
        let idle = session(status: .idle)
        XCTAssertNil(idle.promptLine)
    }

    func testTurnElapsedUsesFinishedAtForDone() {
        let done = session(status: .done, turnAgo: 100, finishedAgo: 10)
        XCTAssertEqual(done.turnElapsed(now: now), 90, accuracy: 0.01)
        let working = session(status: .working, turnAgo: 30)
        XCTAssertEqual(working.turnElapsed(now: now), 30, accuracy: 0.01)
    }

    // MARK: Config & Store

    func testConfigDecodingIsTolerant() throws {
        let data = Data(#"{"hideWhenIdle": false, "doneDisplaySeconds": 12}"#.utf8)
        let cfg = try JSONDecoder().decode(IslandConfig.self, from: data)
        XCTAssertFalse(cfg.hideWhenIdle)
        XCTAssertEqual(cfg.doneDisplaySeconds, 12)
        XCTAssertTrue(cfg.autoLaunch)
        XCTAssertEqual(cfg.staleMinutes, 120)
        XCTAssertEqual(cfg.maxVisibleSessions, 5)
    }

    func testStoreConfigPIDAndLegacySessionCleanup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("island-store-\(UUID().uuidString)")
        let store = SessionStore(directory: dir, environment: [:])
        store.ensureDirectories()

        try Data(#"{"hideWhenIdle": false}"#.utf8).write(to: store.configFileURL)
        XCTAssertFalse(store.loadConfig().hideWhenIdle)

        // 旧版本遗留的 sessions/*.json 会在启动时被清理，不再作为状态载体。
        let legacy = dir.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("old.json"))
        store.removeLegacySessions()
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))

        store.writePID(4242)
        XCTAssertEqual(try String(contentsOf: store.pidFileURL, encoding: .utf8), "4242")
        store.removePID(ifEquals: 9999)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.pidFileURL.path))
        store.removePID(ifEquals: 4242)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.pidFileURL.path))

        try? FileManager.default.removeItem(at: dir)
    }

    func testSessionStateDecodingFromHookJSON() throws {
        let json = """
        {
          "version": 1,
          "sessionId": "abc-123",
          "cwd": "/tmp/my-proj",
          "project": "my-proj",
          "model": "claude-opus-5-5",
          "status": "working",
          "activity": "编辑 App.swift",
          "tool": "Edit",
          "prompt": "修复 bug",
          "turnStartedAt": 1797800000000,
          "updatedAt": 1797800005000,
          "subagents": 1,
          "recent": [{"ts": 1797800001000, "text": "读取 App.swift", "ok": true}],
          "unknownField": "ignored"
        }
        """
        let state = try JSONDecoder().decode(SessionState.self, from: Data(json.utf8))
        XCTAssertEqual(state.sessionId, "abc-123")
        XCTAssertEqual(state.status, .working)
        XCTAssertEqual(state.displayProject, "my-proj")
        XCTAssertEqual(state.modelShort, "Opus 5.5")
        XCTAssertEqual(state.subagents, 1)
        XCTAssertEqual(state.recent?.first?.ok, true)
    }

    // MARK: RefreshScheduler

    func testNextDeadlineIsNilWhenNothingNeedsTimeDrivenRefresh() {
        let deadline = RefreshScheduler.nextDeadline(
            rawSessions: [], snapshot: .empty, config: IslandConfig(), now: now
        )
        XCTAssertNil(deadline, "没有会话时不应安排任何定时唤醒")
    }

    func testStaleHiddenRawSessionDoesNotScheduleWakeups() {
        let stale = session(id: "w", status: .working, updatedAgo: 10_000)
        let snap = SnapshotBuilder.build(
            sessions: [stale], now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        XCTAssertTrue(snap.isEmpty)
        XCTAssertNil(RefreshScheduler.nextDeadline(
            rawSessions: [stale], snapshot: snap, config: IslandConfig(), now: now
        ))
    }

    func testWorkingSessionSchedulesTickAtNextWholeSecond() {
        let working = session(id: "w", status: .working)
        let snap = SnapshotBuilder.build(
            sessions: [working], now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        let deadline = RefreshScheduler.nextDeadline(
            rawSessions: [working], snapshot: snap, config: IslandConfig(), now: now
        )
        XCTAssertEqual(deadline, Date(timeIntervalSince1970: floor(now.timeIntervalSince1970) + 1))
    }

    func testDoneSessionSchedulesAutoHideDeadline() {
        let done = session(id: "d", status: .done, finishedAgo: 2)
        let cfg = IslandConfig()
        let snap = SnapshotBuilder.build(
            sessions: [done], now: now, config: cfg, isProcessAlive: { _ in true }
        )
        let deadline = RefreshScheduler.nextDeadline(
            rawSessions: [done], snapshot: snap, config: cfg, now: now
        )
        XCTAssertEqual(deadline, now.addingTimeInterval(cfg.doneDisplaySeconds - 2))
    }

    func testEndedFileSchedulesCleanupAfterGracePeriod() {
        let ended = session(id: "e", status: .ended, updatedAgo: 20, turnAgo: 20)
        let snap = SnapshotBuilder.build(
            sessions: [ended], now: now, config: IslandConfig(), isProcessAlive: { _ in true }
        )
        let deadline = RefreshScheduler.nextDeadline(
            rawSessions: [ended], snapshot: snap, config: IslandConfig(), now: now
        )
        XCTAssertEqual(deadline, now.addingTimeInterval(40))
    }

    func testHiddenIdleSessionSchedulesNoWakeups() {
        let idle = session(id: "i", status: .idle, pid: 4242)
        let cfg = IslandConfig(hideWhenIdle: true)
        let snap = SnapshotBuilder.build(
            sessions: [idle], now: now, config: cfg, isProcessAlive: { _ in true }
        )
        XCTAssertNil(RefreshScheduler.nextDeadline(
            rawSessions: [idle], snapshot: snap, config: cfg, now: now
        ))
    }

    func testVisibleIdleSessionWithPIDProbesProcessPeriodically() {
        let idle = session(id: "i", status: .idle, pid: 4242)
        let cfg = IslandConfig(hideWhenIdle: false)
        let snap = SnapshotBuilder.build(
            sessions: [idle], now: now, config: cfg, isProcessAlive: { _ in true }
        )
        let deadline = RefreshScheduler.nextDeadline(
            rawSessions: [idle], snapshot: snap, config: cfg, now: now
        )
        XCTAssertEqual(deadline, now.addingTimeInterval(RefreshScheduler.idleProcessProbeInterval))
    }

    func testShouldPruneRespectsGracePeriods() {
        let freshEnded = session(id: "e", status: .ended, updatedAgo: 10, turnAgo: 10)
        XCTAssertFalse(RefreshScheduler.shouldPrune([freshEnded], now: now))
        let oldEnded = session(id: "e", status: .ended, updatedAgo: 61, turnAgo: 61)
        XCTAssertTrue(RefreshScheduler.shouldPrune([oldEnded], now: now))
        let freshDone = session(id: "d", status: .done, finishedAgo: 60)
        XCTAssertFalse(RefreshScheduler.shouldPrune([freshDone], now: now))
    }
}

private extension SessionState {
    func withSince(_ value: Double) -> SessionState {
        var copy = self
        copy.since = value
        copy.updatedAt = value
        return copy
    }
}
