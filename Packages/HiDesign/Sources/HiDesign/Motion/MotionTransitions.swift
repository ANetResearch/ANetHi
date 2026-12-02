// transitions.dev 条目的 SwiftUI 实现（自写，只取时长 / 缓动 / 位移 / 缩放 / 模糊参数；编号见规格 9.1）。
// 一切动效都走这里或 `Motion`，且都有减弱动效降级。
import SwiftUI

public extension Motion.td {
    /// Toggle 27 / Magnetic slider 38 的弹性曲线。
    static func toggle(_ d: Double = medium) -> Animation { .timingCurve(0.34, 1.35, 0.64, 1, duration: d) }
    static func magneticSnap(_ d: Double = 0.38) -> Animation { .timingCurve(0.34, 1.45, 0.64, 1, duration: d) }
    static func easeOut(_ d: Double = fast) -> Animation { .timingCurve(0, 0, 0.58, 1, duration: d) }
    /// Number subtle change 36：455 ms。
    static let numberChange = 0.455
    /// Streaming text 30：词间隔 60 ms、淡入 350 ms、模糊 1。
    static let streamGap = 0.06, streamFade = 0.35, streamBlur: CGFloat = 1
    /// Thinking states 28：停留 2000、切换 150、间隔 50、位移 8、模糊 2。
    static let thinkingHold = 2.0, thinkingSwap = 0.15, thinkingGap = 0.05
    /// Shimmer text 15：2000 ms 线性。
    static let shimmer = 2.0
    /// Skeleton pulse 14：1000 ms，最低不透明度 .5。
    static let pulse = 1.0, pulseMin = 0.5
    /// Error shake 12：回到中性前停留 3000 ms，再用 280 ms 复位。
    static let shakeRevealHold = 3.0, shakeRevert = 0.28
}

public extension AnyTransition {
    /// Text states swap 04：位移 4、模糊 2、150 ms ease-in-out（进出各自方向相反：旧文字上移淡出，新文字自下淡入）。
    static var tdTextSwap: AnyTransition {
        .asymmetric(insertion: .blurFade(blur: Motion.td.blur2, dy: Motion.td.d4), removal: .blurFade(blur: Motion.td.blur2, dy: -Motion.td.d4))
    }
    /// Toast 22：自下 16、模糊 2、缩放 .97。
    static var tdToast: AnyTransition { .blurFade(blur: Motion.td.blur2, dy: 16, scale: Motion.td.scale97) }
    /// Modal 06：缩放 .96 + 淡入。
    static var tdModal: AnyTransition { .scale(scale: Motion.td.scale96).combined(with: .opacity) }
    /// Page side-by-side 08：位移 8、模糊 3；`forward` = 新页从右（较大索引）进、旧页向左出。
    static func tdPage(forward: Bool) -> AnyTransition {
        let d = Motion.td.d8 * (forward ? 1 : -1)
        return .asymmetric(
            insertion: .modifier(active: TdSlideBlur(dx: d, active: true), identity: TdSlideBlur(dx: d, active: false)),
            removal: .modifier(active: TdSlideBlur(dx: -d, active: true), identity: TdSlideBlur(dx: -d, active: false)))
    }
}

struct TdSlideBlur: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let dx: CGFloat
    let active: Bool
    func body(content: Content) -> some View {
        content.opacity(active ? 0 : 1).offset(x: active && !reduce ? dx : 0).blur(radius: active && !reduce ? Motion.td.blur3 : 0)
    }
}

/// Texts reveal 18：500 ms smooth-out、自下 12、模糊 3、逐项错开 40 ms。`index` 为项序号。减弱动效：只淡入（150 ms）。
public struct TdTextsReveal: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let index: Int
    let active: Bool
    @State private var shown = false
    public func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduce ? 0 : Motion.td.d12)
            .blur(radius: shown || reduce ? 0 : Motion.td.blur3)
            .onChange(of: active, initial: true) { _, on in
                if on {
                    withAnimation(reduce ? Motion.td.smoothOut(Motion.td.quick) : Motion.td.smoothOut(Motion.td.verySlow).delay(Motion.td.stagger * Double(index))) { shown = true }
                } else { shown = false }
            }
    }
}

public extension View {
    func tdTextsReveal(index: Int = 0, active: Bool = true) -> some View { modifier(TdTextsReveal(index: index, active: active)) }

    /// Shimmer text 15：一条高光带（2000 ms 线性）扫过 muted 文字。减弱动效：静态。
    func tdShimmer(_ active: Bool = true) -> some View { modifier(TdShimmer(active: active)) }

    /// Streaming text 30：单个词到达时淡入 350 ms + 模糊 1（调用方控制 ≤ 12 个在途词；热 / 低电量时关闭模糊）。
    func tdStreamIn(_ arrived: Bool) -> some View { modifier(TdStreamIn(arrived: arrived)) }
}

private struct TdShimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let active: Bool
    func body(content: Content) -> some View {
        if active && !reduce {
            content
                .foregroundStyle(Color.sh.mutedForeground)
                .overlay {
                    TimelineView(.animation) { ctx in
                        let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Motion.td.shimmer) / Motion.td.shimmer
                        GeometryReader { g in
                            LinearGradient(colors: [.clear, Color.sh.foreground, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: g.size.width * 0.5)
                                .offset(x: -g.size.width * 0.5 + (g.size.width * 1.5) * t)
                        }
                    }
                    .mask(content)
                }
        } else { content }
    }
}

private struct TdStreamIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let arrived: Bool
    func body(content: Content) -> some View {
        let heavy = ProcessInfo.processInfo.isLowPowerModeEnabled || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.fair.rawValue
        content
            .opacity(arrived ? 1 : 0)
            .blur(radius: arrived || reduce || heavy ? 0 : Motion.td.streamBlur)
            .animation(reduce ? nil : .easeOut(duration: Motion.td.streamFade), value: arrived)
    }
}
