import SwiftUI

/// shadcn Progress：线性（h 8、`primary`/20 轨道）与 `.ring`（3 pt 环，包住 40 pt 按钮；按住批准 0 → 1 用 1.2 s）。
public enum ShProgressStyle: Sendable { case linear, ring(diameter: CGFloat, onPrimary: Bool = false) }

public struct ShProgress: View {
    var value: Double
    var style: ShProgressStyle
    public init(value: Double, style: ShProgressStyle = .linear) { self.value = min(1, max(0, value)); self.style = style }
    public var body: some View {
        switch style {
        case .linear:
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.sh.primary.opacity(0.2))
                    Capsule().fill(Color.sh.primary).frame(width: g.size.width * value)
                }
            }
            .frame(height: 8)
            .accessibilityElement().accessibilityValue("\(Int(value * 100))%")
        case .ring(let d, let onPrimary):
            ZStack {
                Circle().stroke((onPrimary ? Color.sh.primaryForeground : Color.sh.primary).opacity(0.3), lineWidth: 3)
                Circle().trim(from: 0, to: value).stroke(onPrimary ? Color.sh.primaryForeground : Color.sh.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .frame(width: d, height: d)
            .accessibilityElement().accessibilityValue("\(Int(value * 100))%")
        }
    }
}
