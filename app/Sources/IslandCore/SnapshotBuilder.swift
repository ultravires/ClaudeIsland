import Foundation

/// 某一时刻灵动岛需要展示的内容（由原始会话状态过滤、排序、截断而来）。
public struct IslandSnapshot: Equatable, Sendable {
    /// 已排序且已按 maxVisibleSessions 截断的展示列表
    public var sessions: [SessionState]
    /// 截断前的可见会话总数
    public var totalCount: Int
    public var runningCount: Int
    public var waitingCount: Int
    public var doneCount: Int
    public var idleCount: Int

    public init(
        sessions: [SessionState] = [],
        totalCount: Int = 0,
        runningCount: Int = 0,
        waitingCount: Int = 0,
        doneCount: Int = 0,
        idleCount: Int = 0
    ) {
        self.sessions = sessions
        self.totalCount = totalCount
        self.runningCount = runningCount
        self.waitingCount = waitingCount
        self.doneCount = doneCount
        self.idleCount = idleCount
    }

    public var isEmpty: Bool { sessions.isEmpty }
    public var overflow: Int { max(0, totalCount - sessions.count) }
    public var hasActive: Bool { runningCount + waitingCount > 0 }
    public var primary: SessionState? { sessions.first }
    /// 图标态聚合状态：等待 > 运行中 > 已完成 > 空闲（空闲显示默认应用图标）。
    public var iconStatus: IslandStatus {
        if waitingCount > 0 { return .waiting }
        if runningCount > 0 { return .working }
        if doneCount > 0 { return .done }
        if idleCount > 0 { return .idle }
        return primary?.status ?? .idle
    }

    public static let empty = IslandSnapshot()
}

public enum SnapshotBuilder {
    public typealias AliveCheck = (Int) -> Bool

    public static func build(
        sessions: [SessionState],
        now: Date,
        config: IslandConfig,
        isProcessAlive: AliveCheck = ProcessProbe.isAlive
    ) -> IslandSnapshot {
        let nowMs = now.islandMs
        let staleMs = config.staleMinutes * 60 * 1000
        let doneWindowMs = config.doneDisplaySeconds * 1000

        var kept: [SessionState] = []
        for s in sessions {
            // 记录了 Claude 本体进程号的会话：进程已退出说明异常结束，直接隐藏。
            if let pid = s.pid, pid > 0, !isProcessAlive(pid) { continue }

            switch s.status {
            case .ended, .unknown:
                continue
            case .working, .waiting:
                if let updated = s.updatedAt ?? s.since, nowMs - updated > staleMs { continue }
            case .done:
                let finished = s.finishedAt ?? s.since ?? 0
                if nowMs - finished > doneWindowMs { continue }
            case .idle:
                if config.hideWhenIdle { continue }
            }
            kept.append(s)
        }

        kept.sort { a, b in
            let ra = rank(a.status), rb = rank(b.status)
            if ra != rb { return ra < rb }
            switch a.status {
            case .waiting, .working:
                // 更早开始的任务排在前面，位置稳定不跳动
                return (a.turnStartedAt ?? a.since ?? 0) < (b.turnStartedAt ?? b.since ?? 0)
            case .done:
                return (a.finishedAt ?? 0) > (b.finishedAt ?? 0)
            default:
                return (a.updatedAt ?? 0) > (b.updatedAt ?? 0)
            }
        }

        let snapshot = IslandSnapshot(
            sessions: kept,
            totalCount: kept.count,
            runningCount: kept.filter { $0.status == .working }.count,
            waitingCount: kept.filter { $0.status == .waiting }.count,
            doneCount: kept.filter { $0.status == .done }.count,
            idleCount: kept.filter { $0.status == .idle }.count
        )

        let cap = max(1, config.maxVisibleSessions)
        if kept.count > cap {
            var capped = snapshot
            capped.sessions = Array(kept.prefix(cap))
            return capped
        }
        return snapshot
    }

    private static func rank(_ status: IslandStatus) -> Int {
        switch status {
        case .waiting: return 0
        case .working: return 1
        case .done: return 2
        case .idle: return 3
        default: return 4
        }
    }
}
