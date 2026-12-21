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

    /// 菜单栏工作态转圈动画的帧数（每帧 20°，一圈 18 帧）。
    static let spinnerFrameCount = 18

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

    /// 菜单栏状态项的状态图标：思考中橙色转圈 / 等待授权黄色举手 / 完成绿色圆点，
    /// 其余状态（空闲/默认）回退为单色应用图标模板。
    @MainActor
    static func statusImage(for status: IslandStatus, frame: Int = 0, height: CGFloat = 16) -> NSImage {
        switch status {
        case .working:
            return spinnerImage(height: height, frame: frame)
        case .waiting:
            return handImage(height: height)
        case .done:
            return dotImage(height: height)
        default:
            return statusItemImage(height: height)
        }
    }

    @MainActor
    private static func spinnerImage(height: CGFloat, frame: Int) -> NSImage {
        let size = CGSize(width: height, height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            let lineWidth = max(1.6, height * 0.12)
            let radius = (height - lineWidth) / 2 - 0.5
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let rotation = Double(frame) / Double(spinnerFrameCount) * 360.0
            let path = NSBezierPath()
            path.appendArc(
                withCenter: center,
                radius: radius,
                startAngle: CGFloat(rotation + 28.8),
                endAngle: CGFloat(rotation + 28.8 + 230.4),
                clockwise: false
            )
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            NSColor.brandWorking.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    @MainActor
    private static func handImage(height: CGFloat) -> NSImage {
        let size = CGSize(width: height, height: height)
        let config = NSImage.SymbolConfiguration(pointSize: height * 0.82, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.brandWaiting]))
        let symbol = NSImage(systemSymbolName: "hand.raised.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let symbol else { return false }
            let maxSide = height * 0.92
            let scale = min(maxSide / max(symbol.size.width, 1), maxSide / max(symbol.size.height, 1))
            let drawSize = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            let drawRect = NSRect(
                x: rect.midX - drawSize.width / 2,
                y: rect.midY - drawSize.height / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = false
        return image
    }

    @MainActor
    private static func dotImage(height: CGFloat) -> NSImage {
        let size = CGSize(width: height, height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            let diameter = max(8, height * 0.44)
            let dotRect = NSRect(
                x: rect.midX - diameter / 2,
                y: rect.midY - diameter / 2,
                width: diameter,
                height: diameter
            )
            NSColor.brandDone.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

private extension NSColor {
    static let brandWorking = NSColor(calibratedRed: 0.93, green: 0.49, blue: 0.32, alpha: 1)
    static let brandWaiting = NSColor(calibratedRed: 1.00, green: 0.72, blue: 0.26, alpha: 1)
    static let brandDone = NSColor(calibratedRed: 0.24, green: 0.84, blue: 0.56, alpha: 1)
}

/// 默认应用图标药丸：左侧橙色马蹄、两条白色横线与右侧绿点。
/// 状态符号由 `StatusSymbolView` 整体替代，不再画在药丸内部。
struct BrandMarkView: View {
    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.height / BrandMark.pillSize.height
            ZStack(alignment: .topLeading) {
                BrandHorseshoe(scale: scale)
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
}

/// 应用图标里的橙色马蹄（约 252° 的圆弧 + 圆头端点）。
struct BrandHorseshoe: View {
    var scale: CGFloat = 1

    var body: some View {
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
            .frame(
                width: BrandMark.horseshoeRadius * 2 * scale,
                height: BrandMark.horseshoeRadius * 2 * scale
            )
    }
}
