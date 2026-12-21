import AppKit
import IslandCore
import SwiftUI

/// 应用图标（AppIcon）药丸造型的共享几何。
/// 菜单栏状态项与屏幕顶部的图标态共用同一套坐标，避免出现两套互不相关的图标。
enum BrandMark {
    /// AppIcon 中药丸的原始宽高比（380 × 120）。
    static let aspectRatio: CGFloat = 380.0 / 120.0
    static let pillSize = CGSize(width: 380, height: 120)

    // 以下坐标均基于 380 × 120 的药丸坐标系（原点在药丸左上角），由 assets/icon-512.png 量取。
    static let horseshoeCenter = CGPoint(x: 61.5, y: 59.75)
    static let horseshoeRadius: CGFloat = 17.75
    static let horseshoeStroke: CGFloat = 9
    static let horseshoeStartDegrees: CGFloat = -47.3
    static let horseshoeSweepDegrees: CGFloat = 252.3
    static let topBarRect = CGRect(x: 109, y: 35, width: 149, height: 16)
    static let bottomBarRect = CGRect(x: 109, y: 68, width: 204, height: 16)
    static let dotRect = CGRect(x: 328.5, y: 34.5, width: 26, height: 26)

    /// 供菜单栏 NSStatusItem 使用的单色模板图标：isTemplate 会自动适配深浅色菜单栏。
    @MainActor
    static func statusItemImage(height: CGFloat = 16) -> NSImage {
        let size = CGSize(width: (height * aspectRatio).rounded(), height: height)
        let image = NSImage(size: size, flipped: true) { rect in
            let scale = rect.height / pillSize.height
            NSColor.white.set()

            let inset: CGFloat = 4
            let pill = NSBezierPath(
                roundedRect: NSRect(
                    x: inset * scale,
                    y: inset * scale,
                    width: rect.width - inset * 2 * scale,
                    height: rect.height - inset * 2 * scale
                ),
                xRadius: 56 * scale,
                yRadius: 56 * scale
            )
            pill.lineWidth = 8 * scale
            pill.stroke()

            let horseshoe = NSBezierPath()
            let steps = 48
            for i in 0...steps {
                let degrees = horseshoeStartDegrees + horseshoeSweepDegrees * CGFloat(i) / CGFloat(steps)
                let radians = degrees * .pi / 180
                let point = NSPoint(
                    x: (horseshoeCenter.x + horseshoeRadius * cos(radians)) * scale,
                    y: (horseshoeCenter.y + horseshoeRadius * sin(radians)) * scale
                )
                if i == 0 {
                    horseshoe.move(to: point)
                } else {
                    horseshoe.line(to: point)
                }
            }
            horseshoe.lineWidth = horseshoeStroke * scale
            horseshoe.lineCapStyle = .round
            horseshoe.lineJoinStyle = .round
            horseshoe.stroke()

            for bar in [topBarRect, bottomBarRect] {
                let radius = bar.height / 2 * scale
                NSBezierPath(
                    roundedRect: NSRect(
                        x: bar.minX * scale,
                        y: bar.minY * scale,
                        width: bar.width * scale,
                        height: bar.height * scale
                    ),
                    xRadius: radius,
                    yRadius: radius
                ).fill()
            }

            NSBezierPath(
                ovalIn: NSRect(
                    x: dotRect.minX * scale,
                    y: dotRect.minY * scale,
                    width: dotRect.width * scale,
                    height: dotRect.height * scale
                )
            ).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// 顶部图标态使用的应用图标药丸：固定保留两条白色横线与右侧绿点，
/// 左侧槽位按状态切换为旋转马蹄 / 举手 / 对勾 / 静态马蹄。
struct BrandMarkView: View {
    let status: IslandStatus

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.height / BrandMark.pillSize.height
            ZStack(alignment: .topLeading) {
                leadingGlyph(scale: scale)
                    .position(
                        x: BrandMark.horseshoeCenter.x * scale,
                        y: BrandMark.horseshoeCenter.y * scale
                    )

                Capsule()
                    .fill(Color.white)
                    .frame(
                        width: BrandMark.topBarRect.width * scale,
                        height: BrandMark.topBarRect.height * scale
                    )
                    .position(
                        x: BrandMark.topBarRect.midX * scale,
                        y: BrandMark.topBarRect.midY * scale
                    )

                Capsule()
                    .fill(Color.white)
                    .frame(
                        width: BrandMark.bottomBarRect.width * scale,
                        height: BrandMark.bottomBarRect.height * scale
                    )
                    .position(
                        x: BrandMark.bottomBarRect.midX * scale,
                        y: BrandMark.bottomBarRect.midY * scale
                    )

                Circle()
                    .fill(Color.islandDone)
                    .frame(
                        width: BrandMark.dotRect.width * scale,
                        height: BrandMark.dotRect.height * scale
                    )
                    .position(
                        x: BrandMark.dotRect.midX * scale,
                        y: BrandMark.dotRect.midY * scale
                    )
            }
        }
    }

    @ViewBuilder
    private func leadingGlyph(scale: CGFloat) -> some View {
        switch status {
        case .working:
            BrandHorseshoe(scale: scale, spinning: true)
        case .waiting:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 38 * scale, weight: .semibold))
                .foregroundStyle(Color.islandWaiting)
                .symbolEffect(.pulse, options: .repeating)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 42 * scale, weight: .semibold))
                .foregroundStyle(Color.islandDone)
        default:
            BrandHorseshoe(scale: scale)
        }
    }
}

/// 应用图标里的橙色马蹄（约 252° 的圆弧 + 圆头端点）；工作状态下绕中心旋转，沿用原旋转弧语义。
struct BrandHorseshoe: View {
    var scale: CGFloat = 1
    var spinning: Bool = false

    var body: some View {
        Group {
            if spinning {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let angle = (t * 300).truncatingRemainder(dividingBy: 360)
                    arc.rotationEffect(.degrees(angle))
                }
            } else {
                arc
            }
        }
        .frame(
            width: BrandMark.horseshoeRadius * 2 * scale,
            height: BrandMark.horseshoeRadius * 2 * scale
        )
    }

    private var arc: some View {
        Circle()
            .trim(from: 0, to: BrandMark.horseshoeSweepDegrees / 360)
            .stroke(
                Color.islandWorking,
                style: StrokeStyle(
                    lineWidth: BrandMark.horseshoeStroke * scale,
                    lineCap: .round
                )
            )
            .rotationEffect(.degrees(BrandMark.horseshoeStartDegrees))
    }
}
