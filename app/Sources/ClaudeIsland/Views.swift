import IslandCore
import SwiftUI

// MARK: - 配色

extension Color {
    static let islandWorking = Color(red: 0.93, green: 0.49, blue: 0.32)      // Claude 珊瑚橙
    static let islandWaiting = Color(red: 1.00, green: 0.72, blue: 0.26)      // 琥珀
    static let islandDone = Color(red: 0.24, green: 0.84, blue: 0.56)         // 绿色
    static let islandText = Color.white.opacity(0.96)
    static let islandTextSecondary = Color.white.opacity(0.64)
    static let islandTextTertiary = Color.white.opacity(0.44)
}

// MARK: - 根视图

/// 真实窗口与离屏快照共用的纯展示视图。
struct IslandContentView: View {
    let snapshot: IslandSnapshot
    let stage: IslandStage
    let now: Date
    var chrome: IslandChrome = .standard

    var body: some View {
        VStack(spacing: 0) {
            if stage == .detail {
                ExpandedIslandView(snapshot: snapshot, now: now)
                    .background(IslandBackground(shape: RoundedRectangle(cornerRadius: 26, style: .continuous)))
            } else if snapshot.sessions.isEmpty {
                if stage == .capsule {
                    IdlePill(height: chrome.idleHeight)
                        .background(IslandBackground(shape: Capsule()))
                } else {
                    iconOnly
                }
            } else if stage == .capsule {
                CompactIslandView(snapshot: snapshot, now: now, height: chrome.collapsedHeight)
                    .background(IslandBackground(shape: Capsule()))
            } else {
                iconOnly
            }
        }
        .padding(.top, chrome.haloTop)
        .padding(.horizontal, chrome.haloX)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var iconOnly: some View {
        IconOnlyView(snapshot: snapshot, height: IslandLayout.iconSize(snapshot: snapshot, chrome: chrome).height)
    }
}

struct IslandRootView: View {
    @ObservedObject var viewModel: IslandViewModel

    var body: some View {
        IslandContentView(
            snapshot: viewModel.snapshot,
            stage: .detail,
            now: viewModel.now,
            chrome: viewModel.chrome
        )
        .contentShape(Rectangle())
        .onExitCommand { viewModel.collapse() }
    }
}

// MARK: - 胶囊背景

// 不给胶囊加外阴影：窗口只比胶囊大一圈 halo，阴影扩散会被窗口边界裁成一块矩形色差。
struct IslandBackground<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        shape
            .fill(Color.black)
            .overlay(
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.11), Color.white.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.white.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            )
    }
}

// MARK: - 状态图标

struct IslandSpinner: View {
    var tint: Color = .islandWorking
    var lineWidth: CGFloat = 2

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = (t * 300).truncatingRemainder(dividingBy: 360)
            Circle()
                .trim(from: 0.08, to: 0.72)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(angle))
        }
        .padding(lineWidth)
    }
}

struct StatusGlyph: View {
    let status: IslandStatus
    var size: CGFloat = 16

    var body: some View {
        Group {
            switch status {
            case .working:
                IslandSpinner(tint: .islandWorking)
            case .waiting:
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: size * 0.78, weight: .semibold))
                    .foregroundStyle(Color.islandWaiting)
                    .symbolEffect(.pulse, options: .repeating)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: size * 0.95, weight: .semibold))
                    .foregroundStyle(Color.islandDone)
            case .idle:
                Circle().fill(Color.white.opacity(0.36))
                    .frame(width: size * 0.42, height: size * 0.42)
            default:
                Circle().fill(Color.white.opacity(0.25))
                    .frame(width: size * 0.42, height: size * 0.42)
            }
        }
        .frame(width: size, height: size)
    }
}

struct ModelBadge: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.62))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.09)))
            .lineLimit(1)
            .fixedSize()
    }
}

struct SubagentBadge: View {
    let count: Int
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "person.2.fill").font(.system(size: 8, weight: .semibold))
            Text("\(count)").font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(Color.white.opacity(0.72))
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.white.opacity(0.09)))
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - 图标态（默认）

/// 默认态占用最小的屏幕空间：无活动（空闲或完成已过展示时长）时显示应用图标药丸；
/// 思考中 / 等待授权 / 刚完成时整体切换为对应的状态符号。
struct IconOnlyView: View {
    let snapshot: IslandSnapshot
    var height: CGFloat = IslandLayout.iconHeight

    var body: some View {
        switch status {
        case .working, .waiting, .done:
            StatusSymbolView(status: status, size: height)
        default:
            BrandMarkView()
                .frame(
                    width: (height * IslandLayout.iconAspectRatio).rounded(),
                    height: height
                )
                .background(IslandBackground(shape: Capsule()))
        }
    }

    private var status: IslandStatus { snapshot.iconStatus }
}

/// 图标态的状态符号：橙色旋转圈（思考中）/ 黄色举手（等待授权）/ 绿色圆点（刚完成）。
struct StatusSymbolView: View {
    let status: IslandStatus
    let size: CGFloat

    var body: some View {
        Group {
            switch status {
            case .working:
                IslandSpinner(tint: .islandWorking, lineWidth: max(2, size * 0.12))
                    .frame(width: size * 0.86, height: size * 0.86)
            case .waiting:
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: size * 0.82, weight: .semibold))
                    .foregroundStyle(Color.islandWaiting)
                    .symbolEffect(.pulse, options: .repeating)
            case .done:
                Circle()
                    .fill(Color.islandDone)
                    .frame(width: max(8, size * 0.44), height: max(8, size * 0.44))
            default:
                EmptyView()
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 空闲态

struct IdlePill: View {
    var height: CGFloat = IslandLayout.idleHeight

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Color.white.opacity(0.32)).frame(width: 6, height: 6)
            Text("空闲")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.50))
        }
        .frame(width: IslandLayout.collapsedIdleWidth, height: height)
    }
}

// MARK: - 收起态

struct CompactIslandView: View {
    let snapshot: IslandSnapshot
    let now: Date
    var height: CGFloat = IslandLayout.collapsedHeight

    var body: some View {
        Group {
            if snapshot.sessions.count == 1, let session = snapshot.primary {
                SingleCompactView(session: session, now: now)
            } else {
                MultiCompactView(snapshot: snapshot, now: now)
            }
        }
        .frame(
            width: IslandLayout.pillSize(snapshot: snapshot, expanded: false).width,
            height: height
        )
    }
}

struct SingleCompactView: View {
    let session: SessionState
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            StatusGlyph(status: session.status, size: 16)

            Text(session.displayProject)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.islandText)
                .lineLimit(1)
                .layoutPriority(1)

            Text(activityText)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(activityColor)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if let subagents = session.subagents, subagents > 0 {
                SubagentBadge(count: subagents)
            }

            if let trailing = trailingText {
                Text(trailing)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.islandTextTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var activityText: String {
        switch session.status {
        case .working: return session.activity ?? "处理中…"
        case .waiting: return session.activity ?? "等待你的确认"
        case .done: return "已完成"
        case .idle: return "等待输入"
        default: return session.activity ?? ""
        }
    }

    private var activityColor: Color {
        switch session.status {
        case .waiting: return .islandWaiting
        case .working: return .islandTextSecondary
        default: return .islandTextSecondary
        }
    }

    private var trailingText: String? {
        switch session.status {
        case .working, .waiting, .done:
            return IslandFormat.elapsed(session.turnElapsed(now: now))
        default:
            return nil
        }
    }
}

struct MultiCompactView: View {
    let snapshot: IslandSnapshot
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            leadingGlyph

            Text(summaryText)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.islandText)
                .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                ForEach(snapshot.sessions.prefix(5)) { session in
                    Circle()
                        .fill(Self.dotColor(for: session.status))
                        .frame(width: 6, height: 6)
                }
                if snapshot.overflow > 0 {
                    Text("+\(snapshot.overflow)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.islandTextTertiary)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var leadingGlyph: some View {
        if snapshot.waitingCount > 0 {
            StatusGlyph(status: .waiting, size: 16)
        } else if snapshot.runningCount > 0 {
            StatusGlyph(status: .working, size: 16)
        } else if snapshot.doneCount > 0 {
            StatusGlyph(status: .done, size: 16)
        } else {
            StatusGlyph(status: .idle, size: 16)
        }
    }

    private var summaryText: String {
        var parts: [String] = []
        if snapshot.waitingCount > 0 { parts.append("\(snapshot.waitingCount) 等待确认") }
        if snapshot.runningCount > 0 { parts.append("\(snapshot.runningCount) 运行中") }
        if snapshot.doneCount > 0 { parts.append("\(snapshot.doneCount) 已完成") }
        if snapshot.idleCount > 0 { parts.append("\(snapshot.idleCount) 空闲") }
        return parts.isEmpty ? "Claude Code" : parts.joined(separator: " · ")
    }

    static func dotColor(for status: IslandStatus) -> Color {
        switch status {
        case .working: return .islandWorking
        case .waiting: return .islandWaiting
        case .done: return .islandDone
        default: return Color.white.opacity(0.28)
        }
    }
}

// MARK: - 展开态

struct ExpandedIslandView: View {
    let snapshot: IslandSnapshot
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .frame(height: IslandLayout.expandedHeaderHeight)
                .padding(.top, IslandLayout.expandedTopPadding)
                .padding(.horizontal, 16)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .padding(.horizontal, 12)

            if snapshot.sessions.isEmpty {
                Text("暂无活动会话")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.islandTextTertiary)
                    .frame(maxWidth: .infinity)
                    .frame(height: IslandLayout.expandedEmptyHeight)
            } else {
                VStack(spacing: IslandLayout.expandedRowSpacing) {
                    ForEach(snapshot.sessions) { session in
                        SessionRow(session: session, now: now)
                            .frame(height: IslandLayout.rowHeight(session))
                    }
                }
                .padding(.horizontal, 8)
            }

            if snapshot.overflow > 0 {
                Text("还有 \(snapshot.overflow) 个会话…")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.islandTextTertiary)
                    .padding(.leading, 16)
                    .frame(height: IslandLayout.expandedOverflowHeight, alignment: .leading)
            }

            Spacer(minLength: 0)
        }
        .padding(.bottom, IslandLayout.expandedBottomPadding)
        .frame(
            width: IslandLayout.expandedWidth,
            height: IslandLayout.pillSize(snapshot: snapshot, expanded: true).height,
            alignment: .top
        )
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.islandWorking)

            Text("Claude Code")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.islandText)

            Text("状态面板")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(Color.islandTextTertiary)

            Spacer(minLength: 6)

            if snapshot.runningCount > 0 {
                HeaderChip(color: .islandWorking, text: "\(snapshot.runningCount) 运行中")
            }
            if snapshot.waitingCount > 0 {
                HeaderChip(color: .islandWaiting, text: "\(snapshot.waitingCount) 等待")
            }
            if snapshot.doneCount > 0 {
                HeaderChip(color: .islandDone, text: "\(snapshot.doneCount) 完成")
            }
        }
    }
}

struct HeaderChip: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.82))
                .lineLimit(1)
                .fixedSize()
        }
    }
}

struct SessionRow: View {
    let session: SessionState
    let now: Date

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusGlyph(status: session.status, size: 16)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(session.displayProject)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.islandText)
                        .lineLimit(1)

                    if let model = session.modelShort {
                        ModelBadge(text: model)
                    }
                    if let subagents = session.subagents, subagents > 0 {
                        SubagentBadge(count: subagents)
                    }

                    Spacer(minLength: 4)

                    if let trailing = trailingText {
                        Text(trailing)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.islandTextTertiary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .frame(height: 18)

                Text(activityText)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(activityColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: 15, alignment: .leading)

                if let third = session.promptLine {
                    HStack(spacing: 4) {
                        Image(systemName: session.status == .done ? "text.bubble" : "text.quote")
                            .font(.system(size: 9, weight: .semibold))
                        Text(third)
                            .font(.system(size: 11, weight: .regular))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundStyle(Color.islandTextTertiary)
                    .frame(height: 13, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(session.status == .waiting ? 0.075 : 0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    session.status == .waiting
                        ? Color.islandWaiting.opacity(0.38)
                        : Color.white.opacity(0.05),
                    lineWidth: 1
                )
        )
    }

    private var activityText: String {
        switch session.status {
        case .working: return session.activity ?? "处理中…"
        case .waiting: return session.activity ?? "等待你的确认"
        case .done: return "任务完成"
        case .idle: return session.activity ?? "等待你的输入"
        default: return session.activity ?? "—"
        }
    }

    private var activityColor: Color {
        switch session.status {
        case .waiting: return .islandWaiting
        case .done: return .islandTextSecondary
        case .idle: return .islandTextTertiary
        default: return .islandTextSecondary
        }
    }

    private var trailingText: String? {
        switch session.status {
        case .working, .waiting, .done:
            return IslandFormat.elapsed(session.turnElapsed(now: now))
        default:
            return nil
        }
    }
}
