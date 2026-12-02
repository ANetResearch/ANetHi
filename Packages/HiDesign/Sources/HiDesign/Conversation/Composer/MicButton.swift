import SwiftUI

/// UX v3 §5.1 / §5.3：页面上**唯一的实心形状**。52 pt 墨色实心圆，纸色图标；按住时长到 76 pt（`Motion.snappy`）。
/// 没有任何横向 / 纵向拖动语义：只有「按下」「抬起」「系统取消」三个事件，交给 `MicGesture` 状态机。
/// 图标：`mic`（静止）/ `arrow-up`（有文字：发送）/ `square`（锁定录音：停止），用 `MorphIcon` 变形（220 ms 级弹簧）。
public struct MicButton: View {
    public enum Glyph: Equatable, Sendable { case mic, send, stop }

    let glyph: Glyph
    let held: Bool
    let diameter: CGFloat
    let label: String
    let onTouchDown: () -> Void
    let onTouchUp: () -> Void
    let onTouchCancelled: () -> Void
    let onSend: () -> Void
    /// VoiceOver / Voice Control / 切换控制的默认动作（等价于一次轻点）。
    let onActivate: () -> Void

    @Environment(\.conversationReduceMotion) private var reduce
    @GestureState private var touching = false
    @State private var down = false
    @State private var downGlyph: Glyph = .mic

    public init(glyph: Glyph, held: Bool, diameter: CGFloat = ConversationTokens.micDiameter, label: String,
                onTouchDown: @escaping () -> Void, onTouchUp: @escaping () -> Void, onTouchCancelled: @escaping () -> Void,
                onSend: @escaping () -> Void, onActivate: @escaping () -> Void) {
        self.glyph = glyph; self.held = held; self.diameter = diameter; self.label = label
        self.onTouchDown = onTouchDown; self.onTouchUp = onTouchUp; self.onTouchCancelled = onTouchCancelled
        self.onSend = onSend; self.onActivate = onActivate
    }

    private var icon: LucideIcon {
        switch glyph { case .mic: .mic; case .send: .arrowUp; case .stop: .stop }
    }

    private var shownDiameter: CGFloat { held ? ConversationTokens.micHeldDiameter : diameter }

    public var body: some View {
        ZStack {
            Circle().fill(Color.sh.foreground)
                .frame(width: shownDiameter, height: shownDiameter)
            MorphIcon(icon, size: 22)
                .foregroundStyle(Color.sh.background)
        }
        .frame(width: diameter, height: diameter)
        // 命中区 60 x 60（规格）：比圆大 4 pt。
        .contentShape(Rectangle().inset(by: -(ConversationTokens.micHit - diameter) / 2))
        .animation(reduce ? .linear(duration: ConversationMotion.reduceDuration) : Motion.snappy, value: held)
        .gesture(drag)
        .onChange(of: touching) { _, now in
            // 手势被系统取消（滚动抢走、弹层）：`onEnded` 不会来。稍等一帧，确认不是正常抬起。
            guard !now, down else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                if down { down = false; onTouchCancelled() }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onActivate() }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, s, _ in s = true }
            .onChanged { _ in
                guard !down else { return }
                down = true
                downGlyph = glyph
                if glyph != .send { onTouchDown() }
            }
            .onEnded { v in
                guard down else { return }
                down = false
                if downGlyph == .send {
                    // 发送是一次普通轻点：抬起时仍在按钮上才算。
                    if abs(v.translation.width) < 24, abs(v.translation.height) < 24 { onSend() }
                } else {
                    onTouchUp()
                }
            }
    }
}
