import AppKit
import Combine
import IslandCore
import SwiftUI

@MainActor
final class IslandViewModel: ObservableObject {
    @Published private(set) var snapshot: IslandSnapshot = .empty
    @Published private(set) var isHovered = false
    @Published private(set) var isPinned = false
    @Published private(set) var now = Date()
    /// 当前屏幕/配置对应的布局外观；菜单栏模式下收起态被限制在菜单栏高度内。
    @Published var chrome: IslandChrome = .standard

    /// 快照/展开态变化、或窗口需要重新布局时回调（由 AppDelegate 设置）。
    var onLayoutNeedsUpdate: (() -> Void)?
    var onVisibilityNeedsUpdate: (() -> Void)?

    var config: IslandConfig = IslandConfig()
    let store: SessionStore
    /// 会话状态的唯一真源（纯内存），由 socket 收到的事件驱动更新。
    let registry = SessionRegistry()

    private var hoverOutWork: DispatchWorkItem?
    private var tickTimer: Timer?
    private var hasStarted = false

    init(store: SessionStore) {
        self.store = store
    }

    /// 渐进式披露阶段：默认图标 → 悬停简易胶囊 → 点击详细面板。
    var stage: IslandStage {
        if isPinned && !snapshot.sessions.isEmpty { return .detail }
        if isHovered { return .capsule }
        return .icon
    }

    var expanded: Bool {
        stage == .detail
    }

    /// 启动时读取配置并做第一次快照。
    func start() {
        config = store.loadConfig()
        hasStarted = true
        refresh(now: Date(), forceLayout: true)
    }

    /// 停止时间驱动的刷新定时器（退出时调用）。
    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    func reloadConfig() {
        config = store.loadConfig()
        refresh(now: Date(), forceLayout: true)
    }

    /// 重算快照。由 socket 事件、菜单操作或按需调度的一次性定时器触发，
    /// 空闲时没有定时器在跑（见 RefreshScheduler）。
    func refresh(now: Date = Date(), forceLayout: Bool = false) {
        guard hasStarted else { return }
        self.now = now
        if RefreshScheduler.shouldPrune(registry.all(), now: now) {
            registry.prune(now: now)
        }
        let sessions = registry.all()
        let next = SnapshotBuilder.build(sessions: sessions, now: now, config: config)
        let changed = next != snapshot
        if changed {
            snapshot = next
            if snapshot.sessions.isEmpty && isPinned { isPinned = false }
        }
        // 调试/自动化验证用：强制保持展开态（锁屏或无鼠标环境下检查展开布局）。
        if ProcessInfo.processInfo.environment["CLAUDE_ISLAND_FORCE_EXPANDED"] == "1", !snapshot.sessions.isEmpty, !isPinned {
            isPinned = true
            notifyLayout()
        }
        if changed || forceLayout {
            notifyLayout()
        }
        scheduleNextRefresh(rawSessions: sessions, now: now)
    }

    /// 只在确实存在时间驱动的变化（耗时秒刷新、done 收起、文件清理）时才挂一次性定时器；
    /// 没有任何会话或会话都处于静态隐藏态时，不挂定时器，App 完全依赖目录事件唤醒。
    private func scheduleNextRefresh(rawSessions: [SessionState], now: Date) {
        tickTimer?.invalidate()
        tickTimer = nil
        guard let deadline = RefreshScheduler.nextDeadline(
            rawSessions: rawSessions,
            snapshot: snapshot,
            config: config,
            now: now
        ) else { return }
        let delay = max(0.05, deadline.timeIntervalSince(now))
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = min(0.1, delay * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    func setHover(_ hovering: Bool) {
        // 菜单栏模式同样允许悬停显示简易胶囊：胶囊仍落在菜单栏高度内，不会遮挡应用窗口；
        // 详细面板只由点击展开。
        hoverOutWork?.cancel()
        hoverOutWork = nil
        if hovering {
            guard !isHovered else { return }
            isHovered = true
            notifyLayout()
        } else {
            // 鼠标移出后稍等片刻再收起，避免在胶囊边缘抖动。
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isHovered else { return }
                self.isHovered = false
                self.notifyLayout()
            }
            hoverOutWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
        }
    }

    /// 点击图标/胶囊进入详细面板，再次点击（或 Esc / 点击外部）回到图标态。
    func togglePinned() {
        guard !snapshot.sessions.isEmpty else { return }
        isPinned.toggle()
        notifyLayout()
    }

    func collapse() {
        isPinned = false
        isHovered = false
        hoverOutWork?.cancel()
        hoverOutWork = nil
        notifyLayout()
    }

    func clearFinished() {
        registry.clearFinished()
        refresh(now: Date(), forceLayout: true)
    }

    // MARK: - Unix socket 请求处理

    /// 处理 hook / CLI 发来的单行 JSON 请求，返回单行 JSON 响应（均以换行结尾）。
    func handleSocketRequest(_ line: Data) -> Data {
        guard let request = UnixSocket.parseJSONObject(line) else {
            return Self.jsonLine(["ok": false, "error": "invalid json"])
        }
        let type = (request["type"] as? String) ?? ""
        switch type {
        case "event":
            guard let event = request["event"] as? [String: Any] else {
                return Self.jsonLine(["ok": false, "error": "missing event"])
            }
            let pid = (request["claudePid"] as? NSNumber)?.intValue
            let next = registry.apply(event: event, claudePid: pid, now: Date())
            if next != nil {
                refresh(now: Date())
            }
            var reply: [String: Any] = ["ok": true]
            if let next { reply["sessionId"] = next.sessionId }
            return Self.jsonLine(reply)

        case "status":
            let sessions = registry.all()
            let encoded = sessions.compactMap { state -> Any? in
                guard let data = try? JSONEncoder().encode(state) else { return nil }
                return try? JSONSerialization.jsonObject(with: data)
            }
            return Self.jsonLine(["ok": true, "pid": Int(getpid()), "sessions": encoded])

        case "clear":
            let mode = (request["mode"] as? String) ?? "finished"
            let cleared = mode == "all" ? registry.clearAll() : registry.clearFinished()
            refresh(now: Date(), forceLayout: true)
            return Self.jsonLine(["ok": true, "cleared": cleared])

        case "ping":
            return Self.jsonLine(["ok": true, "pid": Int(getpid())])

        default:
            return Self.jsonLine(["ok": false, "error": "unknown request type"])
        }
    }

    private static func jsonLine(_ object: [String: Any]) -> Data {
        var data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{\"ok\":false}".utf8)
        data.append(0x0A)
        return data
    }

    private func notifyLayout() {
        // 可能由 SwiftUI 手势回调触发，异步到下一轮 RunLoop 再改窗口，避免 “modifying state during view update”。
        DispatchQueue.main.async { [weak self] in
            self?.onLayoutNeedsUpdate?()
        }
    }
}
