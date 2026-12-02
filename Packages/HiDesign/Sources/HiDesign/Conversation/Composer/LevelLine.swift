import SwiftUI

/// UX v3 §5.3：2 pt 电平线，振幅 2…10 pt。自定义 `Path`，放在独立的 `TimelineView(.animation(minimumInterval: 1/20))` 里
/// （温度 >= `.fair` 时降到 10 fps，R14），不在被观察的流状态里。`level` 是闭包，只在每帧读取：
/// 录音器每 ~80 ms 更新一次电平，这里做平滑插值，所以线条不会一格一格地跳。减弱动效：不动，只随电平改变振幅。
public struct LevelLine: View {
    let level: () -> Float

    @Environment(\.conversationReduceMotion) private var reduce
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var smoother = LevelSmoother()

    public init(level: @escaping () -> Float) { self.level = level }

    public static let minAmplitude: CGFloat = 2
    public static let maxAmplitude: CGFloat = 10
    private var interval: Double { ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.fair.rawValue ? 0.1 : 0.05 }

    public var body: some View {
        TimelineView(.animation(minimumInterval: interval, paused: reduce)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let amp = Self.minAmplitude + (Self.maxAmplitude - Self.minAmplitude) * CGFloat(smoother.step(target: level(), at: t))
            Canvas { gc, size in
                var p = Path()
                let midY = size.height / 2
                let phase = reduce ? 0 : t * 5
                var x: CGFloat = 0
                p.move(to: CGPoint(x: 0, y: midY))
                while x <= size.width {
                    // 两端收拢到 0，中间最大：像一根被说话声拨动的线。
                    let env = sin(.pi * Double(x / max(1, size.width)))
                    let y = midY + CGFloat(sin(Double(x) / 22 + phase) * env) * amp * 0.5
                    p.addLine(to: CGPoint(x: x, y: y))
                    x += 2
                }
                gc.stroke(p, with: .color(ConversationTokens.ink(ConversationTokens.Ink.full, dark: scheme == .dark, highContrast: contrast == .increased)),
                          style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(height: Self.maxAmplitude + 4)
        .accessibilityHidden(true)
    }
}

/// 一阶平滑（上冲快、回落慢）。引用类型放在 `@State` 里，在 `TimelineView` 每帧更新（不触发重绘）。
final class LevelSmoother {
    private var value: Float = 0
    private var last: Double?
    func step(target: Float, at t: Double) -> Float {
        let dt = Float(min(0.2, max(0, t - (last ?? t))))
        last = t
        let rate: Float = target > value ? 14 : 5
        value += (target - value) * min(1, rate * dt)
        return max(0, min(1, value))
    }
}
