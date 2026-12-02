import HiCore
import SwiftUI

/// 按住确认的文字（`Hold to allow`、`Hold to confirm`）：字下的发丝线在按住时从左向右填满（600 ms 线性），提前松手 150 ms 回缩。
/// 触感：开始 rigid，每 0.2 s 一次 rigid 小跳，完成 `.success`。VoiceOver / Switch Control：默认动作调用 `onAssistive`
/// （调用方应弹确认 alert，如 "Allow Research to delete 14 files?"），所以无障碍用户不需要按住。
/// 行为沿用 `HiHoldModel`（满时长恰好触发一次）。
public struct HoldWord: View {
    let title: String
    let secondary: Bool
    let duration: Double
    let onConfirm: () -> Void
    let onAssistive: () -> Void

    @Environment(\.conversationReduceMotion) private var reduce
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @GestureState private var touching = false
    @State private var model = HiHoldModel()
    @State private var progress: Double = 0
    @State private var ticker: Task<Void, Never>?

    public init(_ title: String, secondary: Bool = false, duration: Double = ConversationMotion.holdFill,
                onAssistive: @escaping () -> Void, onConfirm: @escaping () -> Void) {
        self.title = title; self.secondary = secondary; self.duration = duration
        self.onAssistive = onAssistive; self.onConfirm = onConfirm
        _model = State(initialValue: HiHoldModel(duration: duration))
    }

    private var level: CGFloat { secondary ? ConversationTokens.Ink.secondaryAction : ConversationTokens.Ink.full }
    private var ink: Color { ConversationTokens.ink(level, dark: scheme == .dark, highContrast: contrast == .increased) }

    public var body: some View {
        Text(title)
            .conversationText(.action, ink: level)
            .lineLimit(1)
            .overlay(alignment: .bottomLeading) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(ink.opacity(0.28)).frame(height: 1.5)
                    Rectangle().fill(ink).frame(height: 1.5).scaleEffect(x: max(0.0001, progress), anchor: .leading)
                }
                .offset(y: 4)
            }
            .frame(minWidth: ConversationTokens.minHit, minHeight: ConversationTokens.minHit, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, s, _ in s = true }
            )
            // GestureState 在抬手和系统取消（滚动抢走）时都会复位：用它而不是 onEnded，避免取消后定时器继续跑并误触发。
            .onChange(of: touching) { _, down in down ? begin() : end() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onAssistive() }
    }

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }

    private func begin() {
        guard !model.isHolding else { return }
        model.begin(at: now())
        ConversationHaptics.rigid()
        ticker?.cancel()
        ticker = Task { @MainActor in
            var lastTick = now()
            while !Task.isCancelled {
                let t = now()
                progress = model.progress(at: t)
                if t - lastTick >= 0.2 { ConversationHaptics.rigid(); lastTick = t }
                if model.tick(at: t) {
                    ConversationHaptics.success()
                    onConfirm()
                    break
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func end() {
        ticker?.cancel(); ticker = nil
        if model.release(at: now()) {
            ConversationHaptics.success()
            onConfirm()
        }
        withAnimation(ConversationMotion.animation(.holdRetract, reduceMotion: reduce)) { progress = 0 }
    }
}
