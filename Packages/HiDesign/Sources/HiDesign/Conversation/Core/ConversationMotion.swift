import SwiftUI
import UIKit

/// UX v3 §8 动效目录 M1…M16 的命名封装。**只**组合 `Motion` 令牌；每一项都有「减弱动效」降级：
/// 仅透明度、<= 150 ms（`Motion.fast`），无位移 / 模糊 / 缩放。只有新到的条目动画；翻看历史绝不重放入场。
public enum ConversationMotion {
    public enum Moment: Sendable, CaseIterable {
        case wordReveal         // M1  单词显现（TextRenderer 里用；这里给每词时长）
        case sendLift           // M2  发送起飞
        case composerClear      // M2  输入行清空
        case captureLanding     // M3  采集落位
        case ageShift           // M4  年龄档下移
        case listeningBloom     // M5  聆听展开
        case liveSettle         // M6  实时字词落定
        case stripRelease       // M7  抽屉松手
        case tabPush            // M8  标签页推入 / 返回
        case waitingArrival     // M9  等待条出现
        case holdRetract        // M10 提前松手回缩
        case approvalOut        // M11 审批改写：旧句淡出
        case approvalIn         // M11 审批改写：新句压缩显现
        case intentLine         // M12 意图行
        case attachMenu         // M13 附加菜单
        case languageSwitch     // M14 语言切换
        case fade               // M15 文字动作淡入
        case scrollToLatest     // M15 回到现在
        case stripDot           // M16 抽屉按钮红点
    }

    /// 调试（`-HiReduceMotion 1`）：强制走「减弱动效」路径。
    nonisolated(unsafe) public static var forceReduceMotion = false

    // MARK: 时长常量（秒）
    public static let wordDuration = 0.22
    public static let wordStagger = Motion.stagger
    public static let revealTotalCap = 0.9
    public static let holdFill = 0.6
    public static let holdRetractDuration = 0.15
    public static let reduceDuration = Motion.fast

    /// M1：每词错开时间；总时长（`wordDuration + stagger × (n-1)`）压到 <= 900 ms。
    public static func stagger(wordCount n: Int) -> Double {
        guard n > 1 else { return 0 }
        return min(wordStagger, max(0, (revealTotalCap - wordDuration) / Double(n - 1)))
    }

    /// 某一时刻的动画。`reduceMotion` 为真时一律 150 ms 线性（调用方应只改透明度）。
    public static func animation(_ m: Moment, reduceMotion: Bool) -> Animation {
        if reduceMotion || forceReduceMotion { return .linear(duration: reduceDuration) }
        switch m {
        case .wordReveal: return Motion.smoothOut(wordDuration)
        case .sendLift: return Motion.lift
        case .composerClear: return Motion.smoothOut(0.16)
        case .captureLanding: return Motion.smoothOut(Motion.medium)
        case .ageShift: return Motion.smooth
        case .listeningBloom: return Motion.smoothOut(0.28)
        case .liveSettle: return .linear(duration: 0.14)
        case .stripRelease: return Motion.smooth
        case .tabPush: return Motion.smoothOut(Motion.medium)
        case .waitingArrival: return Motion.smoothOut(Motion.base)
        case .holdRetract: return .linear(duration: holdRetractDuration)
        case .approvalOut: return Motion.smoothOut(0.16)
        case .approvalIn: return Motion.smoothOut(0.22)
        case .intentLine: return Motion.smoothOut(Motion.fast)
        case .attachMenu: return Motion.smoothOut(Motion.base)
        case .languageSwitch: return Motion.smoothOut(Motion.base)
        case .fade: return Motion.smoothOut(Motion.fast)
        case .scrollToLatest: return Motion.smooth
        case .stripDot: return Motion.bouncy
        }
    }

    /// 出现 / 消失的转场。减弱动效：仅透明度。
    public static func transition(_ m: Moment, reduceMotion: Bool) -> AnyTransition {
        if reduceMotion || forceReduceMotion { return .opacity }
        switch m {
        case .intentLine: return .blurFade(blur: Motion.blurSm, dy: 4)
        case .waitingArrival: return .blurFade(blur: 0, dy: 8)
        case .captureLanding: return .blurFade(blur: 6, dy: 0, scale: 0.96)
        case .attachMenu: return .blurFade(blur: 0, dy: 12)
        case .approvalOut, .approvalIn, .ageShift, .languageSwitch, .fade: return .opacity
        default: return .opacity
        }
    }

    /// `withAnimation`，减弱动效时同样走 150 ms 淡变（不是直接跳）。
    @MainActor public static func perform(_ m: Moment, _ body: () -> Void) {
        withAnimation(animation(m, reduceMotion: UIAccessibility.isReduceMotionEnabled || forceReduceMotion), body)
    }
}

public extension View {
    /// 绑定到某个值的动画，自动按「减弱动效」降级。
    func conversationAnimation<V: Equatable>(_ m: ConversationMotion.Moment, value: V) -> some View {
        modifier(ConversationAnimationModifier(moment: m, value: value))
    }
}

private struct ConversationAnimationModifier<V: Equatable>: ViewModifier {
    @Environment(\.conversationReduceMotion) private var reduce
    let moment: ConversationMotion.Moment
    let value: V
    func body(content: Content) -> some View {
        content.animation(ConversationMotion.animation(moment, reduceMotion: reduce), value: value)
    }
}

public extension EnvironmentValues {
    /// 系统「减弱动效」或调试 `-HiReduceMotion 1`。新代码用它代替 `\.accessibilityReduceMotion`（后者在 SwiftUI 里只读，无法被调试覆盖）。
    var conversationReduceMotion: Bool { accessibilityReduceMotion || ConversationMotion.forceReduceMotion }
}

/// 触感（§8 末）：`soft` 发送 / 落位，`light` 抽屉就位前，`rigid` 按住开始，`success` 完成，`warning` 仅用于错误抖动。
@MainActor public enum ConversationHaptics {
    public static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    public static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    public static func rigid() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
    public static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    public static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}
