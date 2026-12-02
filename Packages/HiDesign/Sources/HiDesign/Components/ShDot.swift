import SwiftUI

/// 品牌红点：**唯一**的红色组件（logo 之外）。用于录音点、未读 / 等待点（规格 2.6、A10）。
/// 调用方必须加 `.accessibilityLabel`。`pulsing`：Skeleton pulse 14（1000 ms，最低 0.5，只在录音时循环）。
public struct ShDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var size: CGFloat
    var pulsing: Bool
    @State private var dim = false
    @State private var popped = false
    public init(size: CGFloat = 8, pulsing: Bool = false) { self.size = size; self.pulsing = pulsing }
    public var body: some View {
        Circle().fill(Color.sh.brand)
            .frame(width: size, height: size)
            .opacity(pulsing && dim && !reduce ? 0.5 : 1)
            .scaleEffect(popped || reduce ? 1 : 0.2)                       // Notification badge 03：pop-in
            .onAppear {
                withAnimation(reduce ? nil : Motion.td.bounce(Motion.td.verySlow)) { popped = true }
                if pulsing && !reduce { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { dim = true } } // lint-ui:allow continuous loop
            }
    }
}
