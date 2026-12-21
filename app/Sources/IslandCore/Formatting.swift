import Foundation

public enum IslandFormat {
    /// 把模型 ID 压缩成适合小徽章的短名，例如 claude-opus-5-5 → Opus 5.5
    public static func shortModel(_ raw: String?) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: "\\[.*?\\]", with: "", options: .regularExpression)
        if let slash = s.lastIndex(of: "/") {
            s = String(s[s.index(after: slash)...])
        }
        guard !s.isEmpty else { return nil }

        let lower = s.lowercased()
        let families: [(key: String, label: String)] = [
            ("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku"), ("fable", "Fable"),
        ]
        for family in families where lower.contains(family.key) {
            let rest = lower[family.key.lowercased().range(of: family.key)!.upperBound...]
            let nums = rest.split(whereSeparator: { !$0.isNumber }).filter { !$0.isEmpty }
            if nums.count >= 2 { return "\(family.label) \(nums[0]).\(nums[1])" }
            if nums.count == 1 { return "\(family.label) \(nums[0])" }
            return family.label
        }

        let chars = Array(s)
        return chars.count > 18 ? String(chars.prefix(17)) + "…" : s
    }

    /// 紧凑耗时：12s / 3m05s / 1h02m
    public static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m\(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h\(String(format: "%02d", (s % 3600) / 60))m"
    }
}
