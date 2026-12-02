// 动效令牌与过渡。只移植 transitions.dev 免费过渡的时长/缓动/行为参数（自写 Swift），
// 不含其 Pro 内容、不复制其源码。参考：Jakub Antalik, transitions.dev。详见 THIRD-PARTY-NOTICES.md。
import SwiftUI
import UIKit

public enum Motion {
    // 时长（秒）
    public static let fast = 0.15, base = 0.25, medium = 0.35, slow = 0.4, slower = 0.5
    public static let stagger = 0.04
    /// cubic-bezier(0.22, 1, 0.36, 1)：主缓动（ease-out-quint 近似）。
    public static func smoothOut(_ d: Double = base) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: d) }
    /// cubic-bezier(0.34, 1.36, 0.64, 1)：轻微回弹。
    public static func bounce(_ d: Double = medium) -> Animation { .timingCurve(0.34, 1.36, 0.64, 1, duration: d) }
    /// morphicons 的 snappy 弹簧（k420 c30）：response = 2π/√k，damping = c/(2√k)。
    public static let snappy = Animation.spring(response: 0.307, dampingFraction: 0.73)
    public static let smooth = Animation.spring(response: 0.482, dampingFraction: 1.0)
    public static let bouncy = Animation.spring(response: 0.363, dampingFraction: 0.40)
    /// UX v3 M2「发送起飞」：输入行文字抬进对话（response 0.38 / damping 0.86）。
    public static let lift = Animation.spring(response: 0.38, dampingFraction: 0.86)
    public static let blurSm: CGFloat = 2, blurMd: CGFloat = 3, blurLg: CGFloat = 8
}

public extension Motion {
    /// `withAnimation` 的减弱动效版：开启「减弱动效」时直接切换。
    @MainActor static func animate(_ a: Animation = smoothOut(), _ body: () -> Void) {
        if UIAccessibility.isReduceMotionEnabled { body() } else { withAnimation(a, body) }
    }
}

public extension View {
    /// 状态变化动画，减弱动效时关闭（颜色等不位移的变化仍应直接切换）。
    func motion<V: Equatable>(_ a: Animation = Motion.smoothOut(), value: V) -> some View {
        modifier(MotionValue(animation: a, value: value))
    }
}

private struct MotionValue<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let animation: Animation
    let value: V
    func body(content: Content) -> some View {
        content.animation(reduce ? nil : animation, value: value)
    }
}

/// 淡入 + 轻微模糊 + 位移 + 缩放。减弱动效：仅 150ms 淡入淡出。
public struct BlurFadeModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var active: Bool
    var blur: CGFloat = Motion.blurSm
    var dy: CGFloat = 8
    var scale: CGFloat = 1
    public func body(content: Content) -> some View {
        content
            .opacity(active ? 0 : 1)
            .blur(radius: active && !reduce ? blur : 0)
            .offset(y: active && !reduce ? dy : 0)
            .scaleEffect(active && !reduce ? scale : 1, anchor: .top)
    }
}

public extension AnyTransition {
    /// 列表插入/结果卡出现：opacity + blur(2) + dy。
    static func blurFade(blur: CGFloat = Motion.blurSm, dy: CGFloat = 8, scale: CGFloat = 1) -> AnyTransition {
        .modifier(active: BlurFadeModifier(active: true, blur: blur, dy: dy, scale: scale),
                  identity: BlurFadeModifier(active: false, blur: blur, dy: dy, scale: scale))
    }
    /// 弹层（Modal/Dropdown）：scale 0.96 + blur。
    static var popIn: AnyTransition { blurFade(blur: Motion.blurMd, dy: 0, scale: 0.96) }
}

/// 错误抖动（transitions.dev Error state shake）。`shake` 每加 1 触发一次。
public struct ShakeEffect: GeometryEffect {
    public var shakes: CGFloat
    public var animatableData: CGFloat { get { shakes } set { shakes = newValue } }
    public init(shakes: CGFloat) { self.shakes = shakes }
    /// transitions.dev Error shake：+6, -6, +4, 0 pt；段长 80/60/80/60 ms（总 280ms），按 trigger 的小数部分分段线性插值。
    public func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: Self.dx(shakes), y: 0))
    }
    /// 小数部分对应的水平位移（pt）。
    public static func dx(_ shakes: CGFloat) -> CGFloat {
        let f = shakes - floor(shakes)
        let knots: [(t: CGFloat, x: CGFloat)] = [(0, 0), (80.0/280, 6), (140.0/280, -6), (220.0/280, 4), (1, 0)]
        var x: CGFloat = 0
        for i in 1..<knots.count where f <= knots[i].t {
            let a = knots[i - 1], b = knots[i]
            x = a.x + (b.x - a.x) * (f - a.t) / (b.t - a.t); break
        }
        return x
    }
}

public extension View {
    /// 每次 `trigger` 变化时水平抖动一次；减弱动效时不抖。
    func shake(trigger: Int) -> some View { modifier(ShakeModifier(trigger: trigger)) }
}

private struct ShakeModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let trigger: Int
    func body(content: Content) -> some View {
        content
            .modifier(ShakeEffect(shakes: CGFloat(trigger)))
            .animation(reduce ? nil : .linear(duration: 0.28), value: trigger)
    }
}

/// 成功对勾：Lucide check 描边绘制（Path.trim）。
public struct AnimatedCheck: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var size: CGFloat = 16
    var color: Color = Color.sh.success
    @State private var progress: CGFloat = 0
    public init(size: CGFloat = 16, color: Color = Color.sh.success) { self.size = size; self.color = color }
    public var body: some View {
        LucideShape(.check)
            .trim(from: 0, to: progress)
            .stroke(color, style: StrokeStyle(lineWidth: 2 * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .onAppear {
                if reduce { progress = 1 } else { withAnimation(Motion.smoothOut(0.5).delay(0.08)) { progress = 1 } }
            }
    }
}

/// 录音脉冲点（reduce 下静止）。
public struct PulseDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var color: Color
    var size: CGFloat
    @State private var on = false
    public init(color: Color = Color.sh.brand, size: CGFloat = 8) { self.color = color; self.size = size }
    public var body: some View {
        Circle().fill(color).frame(width: size, height: size)
            .opacity(on && !reduce ? 0.35 : 1)
            .onAppear { if !reduce { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { on = true } } }
    }
}

@MainActor public enum Haptics {
    public static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    public static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    public static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    public static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}
