import Foundation

/// 会话状态；与插件脚本写入的 JSON 字段一一对应。
public enum IslandStatus: String, Codable, Sendable {
    case working
    case waiting
    case idle
    case done
    case ended
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = IslandStatus(rawValue: raw) ?? .unknown
    }
}

public struct RecentActivity: Codable, Sendable, Equatable {
    public var ts: Double?
    public var text: String
    public var ok: Bool?

    public init(ts: Double? = nil, text: String, ok: Bool? = nil) {
        self.ts = ts
        self.text = text
        self.ok = ok
    }
}

public struct SessionState: Codable, Sendable, Identifiable, Equatable {
    public var version: Int?
    public var sessionId: String
    public var cwd: String?
    public var project: String?
    public var model: String?
    public var status: IslandStatus
    public var activity: String?
    public var tool: String?
    public var toolDetail: String?
    public var toolActivity: String?
    public var prompt: String?
    public var since: Double?
    public var turnStartedAt: Double?
    public var startedAt: Double?
    public var updatedAt: Double?
    public var finishedAt: Double?
    public var subagents: Int?
    public var lastSubagent: String?
    public var pid: Int?
    public var notice: String?
    public var lastMessage: String?
    public var recent: [RecentActivity]?
    public var transcriptPath: String?
    public var permissionMode: String?
    public var turnCount: Int?
    public var reason: String?

    public init(
        version: Int? = 1,
        sessionId: String,
        cwd: String? = nil,
        project: String? = nil,
        model: String? = nil,
        status: IslandStatus,
        activity: String? = nil,
        tool: String? = nil,
        toolDetail: String? = nil,
        toolActivity: String? = nil,
        prompt: String? = nil,
        since: Double? = nil,
        turnStartedAt: Double? = nil,
        startedAt: Double? = nil,
        updatedAt: Double? = nil,
        finishedAt: Double? = nil,
        subagents: Int? = nil,
        lastSubagent: String? = nil,
        pid: Int? = nil,
        notice: String? = nil,
        lastMessage: String? = nil,
        recent: [RecentActivity]? = nil,
        transcriptPath: String? = nil,
        permissionMode: String? = nil,
        turnCount: Int? = nil,
        reason: String? = nil
    ) {
        self.version = version
        self.sessionId = sessionId
        self.cwd = cwd
        self.project = project
        self.model = model
        self.status = status
        self.activity = activity
        self.tool = tool
        self.toolDetail = toolDetail
        self.toolActivity = toolActivity
        self.prompt = prompt
        self.since = since
        self.turnStartedAt = turnStartedAt
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.finishedAt = finishedAt
        self.subagents = subagents
        self.lastSubagent = lastSubagent
        self.pid = pid
        self.notice = notice
        self.lastMessage = lastMessage
        self.recent = recent
        self.transcriptPath = transcriptPath
        self.permissionMode = permissionMode
        self.turnCount = turnCount
        self.reason = reason
    }

    public var id: String { sessionId }

    public var displayProject: String {
        if let project, !project.isEmpty { return project }
        if let cwd, !cwd.isEmpty { return (cwd as NSString).lastPathComponent }
        return "Claude Code"
    }

    public var modelShort: String? { IslandFormat.shortModel(model) }

    /// 悬停展开后第三行展示的内容：进行中显示用户的任务，完成后显示 Claude 的回复摘要。
    public var promptLine: String? {
        let candidate: String?
        switch status {
        case .done:
            candidate = lastMessage ?? prompt
        case .working, .waiting:
            candidate = prompt ?? notice
        default:
            candidate = nil
        }
        guard let candidate else { return nil }
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 当前回合/任务的起始时间（毫秒）。
    public var turnStartMs: Double? {
        turnStartedAt ?? since ?? startedAt ?? updatedAt
    }

    /// 本轮耗时；已完成的会话计算到 finishedAt 为止。
    public func turnElapsed(now: Date) -> TimeInterval {
        let endMs: Double
        if status == .done, let finishedAt {
            endMs = finishedAt
        } else {
            endMs = now.timeIntervalSince1970 * 1000
        }
        guard let start = turnStartMs else { return 0 }
        return max(0, (endMs - start) / 1000)
    }
}

public extension Double {
    /// 毫秒时间戳 → Date
    var islandDate: Date { Date(timeIntervalSince1970: self / 1000) }
}

public extension Date {
    /// Date → 毫秒时间戳（与插件 JSON 保持一致）
    var islandMs: Double { timeIntervalSince1970 * 1000 }
}
