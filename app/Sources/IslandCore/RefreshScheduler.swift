import Foundation

/// 计算 App 下一次需要重算快照的时刻（纯函数，便于单测）。
/// 返回 nil 表示没有任何时间驱动的变化，App 可以完全休眠，只等目录事件唤醒。
public enum RefreshScheduler {
    /// 与 SessionRegistry.prune 的保留期约定保持一致。
    public static let endedCleanupGraceSeconds: TimeInterval = 60
    public static let doneRetentionSeconds: TimeInterval = 24 * 3600
    /// 空闲态会话带 pid 时，低频复查进程是否被强杀（无事件驱动可用）。
    public static let idleProcessProbeInterval: TimeInterval = 5
    /// 到期时刻已经在过去时稍作延后，避免同步重入或忙等。
    private static let minimumDelay: TimeInterval = 0.05

    /// 是否有已经过了保留期、可以被清理的会话文件。
    public static func shouldPrune(_ sessions: [SessionState], now: Date) -> Bool {
        let nowMs = now.islandMs
        for s in sessions {
            switch s.status {
            case .ended:
                if nowMs - (s.since ?? 0) > endedCleanupGraceSeconds * 1000 { return true }
            case .done:
                if let finished = s.finishedAt, nowMs - finished > doneRetentionSeconds * 1000 { return true }
            default:
                break
            }
        }
        return false
    }

    public static func nextDeadline(
        rawSessions: [SessionState],
        snapshot: IslandSnapshot,
        config: IslandConfig,
        now: Date
    ) -> Date? {
        var deadlines: [Date] = []
        let visible = snapshot.sessions
        let hasLiveTurn = visible.contains { $0.status == .working || $0.status == .waiting }

        if hasLiveTurn {
            // 进行中的耗时文案按秒刷新，对齐到下一个整秒。
            let nextSecond = floor(now.timeIntervalSince1970) + 1
            deadlines.append(Date(timeIntervalSince1970: nextSecond))
        }

        for s in visible {
            switch s.status {
            case .done:
                let finishedMs = s.finishedAt ?? s.since ?? 0
                let at = finishedMs / 1000 + config.doneDisplaySeconds
                deadlines.append(Date(timeIntervalSince1970: at))
            case .idle:
                if let pid = s.pid, pid > 0 {
                    deadlines.append(now.addingTimeInterval(idleProcessProbeInterval))
                }
            default:
                break
            }
        }

        for s in rawSessions {
            switch s.status {
            case .ended:
                // 已结束会话文件在宽限期后被清理；已经可清理的由本次刷新处理。
                let sinceMs = s.since ?? s.updatedAt ?? 0
                let at = sinceMs / 1000 + endedCleanupGraceSeconds
                if at * 1000 > now.islandMs {
                    deadlines.append(Date(timeIntervalSince1970: at))
                }
            case .done:
                guard let finished = s.finishedAt else { break }
                let at = finished / 1000 + doneRetentionSeconds
                if at * 1000 > now.islandMs {
                    deadlines.append(Date(timeIntervalSince1970: at))
                }
            default:
                break
            }
        }

        guard let earliest = deadlines.min() else { return nil }
        return max(earliest, now.addingTimeInterval(minimumDelay))
    }
}
