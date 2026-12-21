import Foundation

/// 会话状态的唯一真源：进程内内存字典，不落盘。
///
/// hook 进程通过 Unix socket 把事件送进 App，由这里调用 `EventReducer` 增量折叠。
/// 所有调用都发生在主线程（App 的 socket handler 会切回 MainActor）。
public final class SessionRegistry {
    private var sessions: [String: SessionState] = [:]

    public init() {}

    /// 应用一条 hook 事件；返回更新后的状态（未知事件返回 nil）。
    @discardableResult
    public func apply(event: [String: Any], claudePid: Int? = nil, now: Date = Date()) -> SessionState? {
        let sessionId = (event["session_id"] as? String) ?? ""
        guard !sessionId.isEmpty else { return nil }
        guard let next = EventReducer.reduce(
            existing: sessions[sessionId], event: event, claudePid: claudePid, now: now
        ) else { return nil }
        sessions[next.sessionId] = next
        return next
    }

    public func all() -> [SessionState] {
        Array(sessions.values)
    }

    public func session(id: String) -> SessionState? {
        sessions[id]
    }

    /// 清除已完成 / 已结束 / 空闲的会话（菜单「清除已完成会话」）。
    @discardableResult
    public func clearFinished() -> Int {
        let before = sessions.count
        sessions = sessions.filter { _, state in
            switch state.status {
            case .done, .ended, .idle, .unknown: return false
            case .working, .waiting: return true
            }
        }
        return before - sessions.count
    }

    /// 清除全部会话状态（`/island clear`）。
    @discardableResult
    public func clearAll() -> Int {
        let count = sessions.count
        sessions.removeAll()
        return count
    }

    /// 清理超过保留期的状态：ended 保留 60 秒，done 保留 24 小时。
    public func prune(now: Date = Date()) {
        let nowMs = now.islandMs
        for (id, state) in sessions {
            switch state.status {
            case .ended:
                let since = state.since ?? state.updatedAt ?? 0
                if nowMs - since > RefreshScheduler.endedCleanupGraceSeconds * 1000 {
                    sessions.removeValue(forKey: id)
                }
            case .done:
                if let finished = state.finishedAt,
                   nowMs - finished > RefreshScheduler.doneRetentionSeconds * 1000 {
                    sessions.removeValue(forKey: id)
                }
            default:
                break
            }
        }
    }
}
