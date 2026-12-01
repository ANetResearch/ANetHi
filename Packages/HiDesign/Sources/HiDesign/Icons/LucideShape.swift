import SwiftUI

/// Lucide 图标（24x24 网格）的静态 Shape；描边 2、圆端点圆拐角在 `Icon` 里设置。
public struct LucideShape: Shape {
    public let icon: LucideIcon
    public init(_ icon: LucideIcon) { self.icon = icon }
    public func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2, oy = rect.minY + (rect.height - 24 * s) / 2
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var p = Path()
        for sub in icon.subpaths {
            let a = sub.pts
            guard a.count >= 2 else { continue }
            p.move(to: pt(a[0], a[1]))
            var i = 2
            while i + 5 < a.count {
                p.addCurve(to: pt(a[i + 4], a[i + 5]), control1: pt(a[i], a[i + 1]), control2: pt(a[i + 2], a[i + 3]))
                i += 6
            }
            if sub.closed { p.closeSubpath() }
        }
        return p
    }
}

/// 静态图标。颜色取 `foregroundStyle`（默认 currentColor）。
public struct Icon: View {
    let icon: LucideIcon
    var size: CGFloat
    var weight: CGFloat
    public init(_ icon: LucideIcon, size: CGFloat = 16, weight: CGFloat = 2) { self.icon = icon; self.size = size; self.weight = weight }
    public var body: some View {
        LucideShape(icon)
            .stroke(style: StrokeStyle(lineWidth: weight * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
