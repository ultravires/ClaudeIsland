import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// 灵动岛 App 的配置，来自 ~/.claude/island/config.json；字段缺失时使用默认值。
public struct IslandConfig: Codable, Sendable, Equatable {
    public var autoLaunch: Bool
    public var hideWhenIdle: Bool
    public var doneDisplaySeconds: Double
    public var staleMinutes: Double
    public var maxVisibleSessions: Int
    /// "main"（默认，主屏）| "mouse"（鼠标所在屏）| "builtin"（内建屏）
    public var screen: String?
    /// 菜单栏模式（默认 true）：状态面板使用紧凑光晕并紧贴菜单栏下方；false 使用标准光晕。
    /// 无论取值如何，默认都不展示顶部悬浮胶囊，只有点击菜单栏图标才弹出状态面板，失去焦点自动隐藏。
    public var menuBarMode: Bool

    public init(
        autoLaunch: Bool = true,
        hideWhenIdle: Bool = false,
        doneDisplaySeconds: Double = 6,
        staleMinutes: Double = 120,
        maxVisibleSessions: Int = 5,
        screen: String? = nil,
        menuBarMode: Bool = true
    ) {
        self.autoLaunch = autoLaunch
        self.hideWhenIdle = hideWhenIdle
        self.doneDisplaySeconds = doneDisplaySeconds
        self.staleMinutes = staleMinutes
        self.maxVisibleSessions = maxVisibleSessions
        self.screen = screen
        self.menuBarMode = menuBarMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = IslandConfig()
        autoLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoLaunch) ?? defaults.autoLaunch
        hideWhenIdle = try c.decodeIfPresent(Bool.self, forKey: .hideWhenIdle) ?? defaults.hideWhenIdle
        doneDisplaySeconds = try c.decodeIfPresent(Double.self, forKey: .doneDisplaySeconds) ?? defaults.doneDisplaySeconds
        staleMinutes = try c.decodeIfPresent(Double.self, forKey: .staleMinutes) ?? defaults.staleMinutes
        maxVisibleSessions = try c.decodeIfPresent(Int.self, forKey: .maxVisibleSessions) ?? defaults.maxVisibleSessions
        screen = try c.decodeIfPresent(String.self, forKey: .screen)
        menuBarMode = try c.decodeIfPresent(Bool.self, forKey: .menuBarMode) ?? defaults.menuBarMode
    }
}

/// 管理 ~/.claude/island 下的配置与运行时文件（config.json / app.pid / island.sock）。
/// 会话状态本身只存在于 App 内存中，不再为每个会话写 JSON 文件。
public final class SessionStore: @unchecked Sendable {
    public let directory: URL
    private let fileManager = FileManager.default

    public init(directory: URL? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) {
        if let directory {
            self.directory = directory
        } else if let override = environment["CLAUDE_ISLAND_DIR"], !override.isEmpty {
            self.directory = URL(fileURLWithPath: override)
        } else {
            self.directory = fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent(".claude/island", isDirectory: true)
        }
    }

    public var socketURL: URL { directory.appendingPathComponent("island.sock") }
    public var pidFileURL: URL { directory.appendingPathComponent("app.pid") }
    public var configFileURL: URL { directory.appendingPathComponent("config.json") }

    public func ensureDirectories() {
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    /// 删除旧版本遗留的 `sessions/*.json` 目录（会话状态已改为纯内存）。
    public func removeLegacySessions() {
        let legacy = directory.appendingPathComponent("sessions", isDirectory: true)
        try? fileManager.removeItem(at: legacy)
    }

    public func loadConfig() -> IslandConfig {
        guard let data = try? Data(contentsOf: configFileURL),
              let cfg = try? JSONDecoder().decode(IslandConfig.self, from: data) else {
            return IslandConfig()
        }
        return cfg
    }

    public func writePID(_ pid: Int32) {
        ensureDirectories()
        try? "\(pid)".write(to: pidFileURL, atomically: true, encoding: .utf8)
    }

    public func removePID(ifEquals pid: Int32) {
        guard let text = try? String(contentsOf: pidFileURL, encoding: .utf8),
              Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) == pid else { return }
        try? fileManager.removeItem(at: pidFileURL)
    }

    public func runningAppPID() -> Int32? {
        guard let text = try? String(contentsOf: pidFileURL, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              ProcessProbe.isAlive(Int(pid)) else { return nil }
        return pid
    }
}

public enum ProcessProbe {
    /// 仅判断进程是否存在（EPERM 说明进程存在但属于其他用户）。
    public static func isAlive(_ pid: Int) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid_t(pid), 0) == 0 { return true }
        return errno == EPERM
    }
}
