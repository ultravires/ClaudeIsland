import CoreGraphics

/// 渐进式披露的三个阶段：默认只显示状态图标 → 悬停显示简易胶囊 → 点击展开详细面板。
public enum IslandStage: String, Equatable, Sendable {
    case icon
    case capsule
    case detail
}

/// 布局外观参数。`.standard` 是原有悬浮胶囊样式；`.menuBar` 把收起态整体压进
/// 系统菜单栏预留高度内（窗口含光晕也不越过菜单栏底边），因此不会遮挡应用窗口内容。
public struct IslandChrome: Equatable, Sendable {
    public var haloX: CGFloat
    public var haloTop: CGFloat
    public var haloBottom: CGFloat
    public var collapsedHeight: CGFloat
    public var idleHeight: CGFloat
    public var iconHeight: CGFloat

    public static let standard = IslandChrome(
        haloX: IslandLayout.haloX,
        haloTop: IslandLayout.haloTop,
        haloBottom: IslandLayout.haloBottom,
        collapsedHeight: IslandLayout.collapsedHeight,
        idleHeight: IslandLayout.idleHeight,
        iconHeight: IslandLayout.iconHeight
    )

    /// 菜单栏模式：窗口高度 + 顶部间距恰好等于菜单栏高度，收起态不侵入应用窗口。
    public static func menuBar(menuBarHeight: CGFloat) -> IslandChrome {
        let haloX: CGFloat = 2
        let haloTop: CGFloat = 2
        let haloBottom: CGFloat = 2
        let available = menuBarHeight - IslandLayout.windowTopMargin - haloTop - haloBottom
        let collapsed = max(18, min(36, available))
        // 图标态沿用应用图标的宽药丸比例；菜单栏模式下压到 18pt 高（约 57pt 宽），
        // 与菜单栏图标尺寸相当，状态项密集时也不会盖住相邻菜单栏图标。
        let icon = min(IslandLayout.iconHeight, collapsed, 18)
        return IslandChrome(
            haloX: haloX,
            haloTop: haloTop,
            haloBottom: haloBottom,
            collapsedHeight: collapsed,
            idleHeight: min(IslandLayout.idleHeight, collapsed),
            iconHeight: icon
        )
    }
}

/// 灵动岛尺寸常量。窗口比胶囊本身大一圈（halo），避免抗锯齿边缘贴到窗口边界被裁切；
/// App 与快照渲染共用同一套计算，保证离屏预览与真实窗口尺寸一致。
public enum IslandLayout {
    public static let haloX: CGFloat = 14
    public static let haloTop: CGFloat = 4
    public static let haloBottom: CGFloat = 14
    /// 窗口顶部距离屏幕顶边的距离
    public static let windowTopMargin: CGFloat = 2

    public static let collapsedHeight: CGFloat = 38
    public static let collapsedSingleWidth: CGFloat = 356
    public static let collapsedMultiWidth: CGFloat = 296
    public static let idleHeight: CGFloat = 26
    public static let collapsedIdleWidth: CGFloat = 86

    /// 默认图标态的高度；菜单栏模式下会进一步压到 collapsedHeight 内。
    public static let iconHeight: CGFloat = 32
    /// 图标态与应用图标中的药丸保持同一比例（380 × 120）。
    public static let iconAspectRatio: CGFloat = 380.0 / 120.0

    /// 默认（空闲）图标态的尺寸：完整应用图标药丸。
    public static func iconSize(chrome: IslandChrome) -> CGSize {
        let height = chrome.iconHeight
        return CGSize(width: (height * iconAspectRatio).rounded(), height: height)
    }

    /// 按状态取图标态尺寸：进行中/等待/完成只显示状态符号，用方形最小命中区；
    /// 空闲或默认时显示完整应用图标药丸。
    public static func iconSize(snapshot: IslandSnapshot, chrome: IslandChrome) -> CGSize {
        switch snapshot.iconStatus {
        case .working, .waiting, .done:
            return CGSize(width: chrome.iconHeight, height: chrome.iconHeight)
        default:
            return iconSize(chrome: chrome)
        }
    }

    public static let expandedWidth: CGFloat = 416
    public static let expandedHeaderHeight: CGFloat = 26
    public static let expandedTopPadding: CGFloat = 10
    public static let expandedBottomPadding: CGFloat = 12
    public static let expandedDividerBlock: CGFloat = 17 // 8 + 1 + 8
    public static let expandedRowSpacing: CGFloat = 6
    public static let expandedEmptyHeight: CGFloat = 44
    public static let expandedRowBaseHeight: CGFloat = 55
    public static let expandedRowPromptExtra: CGFloat = 17
    public static let expandedOverflowHeight: CGFloat = 22

    public static func rowHeight(_ session: SessionState) -> CGFloat {
        expandedRowBaseHeight + (hasThirdLine(session) ? expandedRowPromptExtra : 0)
    }

    public static func hasThirdLine(_ session: SessionState) -> Bool {
        session.promptLine != nil
    }

    /// 胶囊本体（不含 halo）的尺寸。
    public static func pillSize(snapshot: IslandSnapshot, expanded: Bool) -> CGSize {
        pillSize(snapshot: snapshot, expanded: expanded, chrome: .standard)
    }

    public static func pillSize(snapshot: IslandSnapshot, expanded: Bool, chrome: IslandChrome) -> CGSize {
        pillSize(snapshot: snapshot, stage: expanded ? .detail : .capsule, chrome: chrome)
    }

    /// 胶囊本体（不含 halo）的尺寸。
    public static func pillSize(snapshot: IslandSnapshot, stage: IslandStage, chrome: IslandChrome) -> CGSize {
        if snapshot.sessions.isEmpty && stage != .detail {
            return stage == .capsule
                ? CGSize(width: collapsedIdleWidth, height: chrome.idleHeight)
                : iconSize(snapshot: snapshot, chrome: chrome)
        }
        switch stage {
        case .icon:
            return iconSize(snapshot: snapshot, chrome: chrome)
        case .capsule:
            let width = snapshot.sessions.count == 1 ? collapsedSingleWidth : collapsedMultiWidth
            return CGSize(width: width, height: chrome.collapsedHeight)
        case .detail:
            let rows = snapshot.sessions
            let rowsHeight = rows.isEmpty
                ? expandedEmptyHeight
                : rows.reduce(CGFloat(0)) { $0 + rowHeight($1) }
                    + CGFloat(max(0, rows.count - 1)) * expandedRowSpacing
            let overflowHeight = snapshot.overflow > 0 ? expandedOverflowHeight : 0
            let height = expandedTopPadding + expandedHeaderHeight + expandedDividerBlock
                + rowsHeight + overflowHeight + expandedBottomPadding
            return CGSize(width: expandedWidth, height: height)
        }
    }

    public static func pillSize(snapshot: IslandSnapshot, stage: IslandStage) -> CGSize {
        pillSize(snapshot: snapshot, stage: stage, chrome: .standard)
    }

    /// 窗口内容尺寸（胶囊 + 四周 halo）。
    public static func windowSize(snapshot: IslandSnapshot, expanded: Bool) -> CGSize {
        windowSize(snapshot: snapshot, expanded: expanded, chrome: .standard)
    }

    public static func windowSize(snapshot: IslandSnapshot, expanded: Bool, chrome: IslandChrome) -> CGSize {
        windowSize(snapshot: snapshot, stage: expanded ? .detail : .capsule, chrome: chrome)
    }

    public static func windowSize(snapshot: IslandSnapshot, stage: IslandStage, chrome: IslandChrome) -> CGSize {
        let pill = pillSize(snapshot: snapshot, stage: stage, chrome: chrome)
        return CGSize(width: pill.width + chrome.haloX * 2, height: pill.height + chrome.haloTop + chrome.haloBottom)
    }

    public static func windowSize(snapshot: IslandSnapshot, stage: IslandStage) -> CGSize {
        windowSize(snapshot: snapshot, stage: stage, chrome: .standard)
    }

    /// 以屏幕顶部水平居中定位窗口；topOffset 用于把窗口整体下移到菜单栏下方。
    public static func windowOrigin(windowSize: CGSize, screenFrame: CGRect, topOffset: CGFloat = 0) -> CGPoint {
        CGPoint(
            x: screenFrame.midX - windowSize.width / 2,
            y: screenFrame.maxY - windowSize.height - windowTopMargin - topOffset
        )
    }
}
