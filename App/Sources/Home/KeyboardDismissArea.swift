import HiCore
import HiDesign
import SwiftUI

/// 点 Stage / Trace 的空白收起键盘（规格 10 项 1）。
///
/// 做法：键盘弹起（输入框有焦点）时，在内容**后面**铺一个无标签的整块 `Button`：内容里的控件（引用角标、Trace 按钮、展开箭头）照常先接触摸，
/// 落在空白（或不可交互的文字）上的点按才到这块 `Button`，所以「不会同时触发下面的东西」。向下拖也收起（Stage 内容比区域矮时 ScrollView 本身不滚，
/// 所以 `.scrollDismissesKeyboard(.interactively)` 不够）。键盘没起来时完全不参与命中测试，原有手势不变。
/// 组合态（拼音候选）先提交标记文本再 resign：`session.dismissKeyboard()` -> `HomeComposer`。
private struct KeyboardDismissAreaModifier: ViewModifier {
    let session: NoteSession

    func body(content: Content) -> some View {
        content.background {
            Button { session.dismissKeyboard() } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(dragDismiss(session))
            .allowsHitTesting(session.isComposerFocused)
            .accessibilityHidden(true)
        }
    }
}

/// 向下拖 = 收键盘（主要是竖向、够长）。
@MainActor private func dragDismiss(_ session: NoteSession) -> some Gesture {
    DragGesture(minimumDistance: 14).onEnded { v in
        if session.isComposerFocused, v.translation.height > 24, abs(v.translation.height) > abs(v.translation.width) { session.dismissKeyboard() }
    }
}

extension View {
    /// 给自带手势（长按等）、会吞掉背后空白按钮的内容用：点按 / 向下拖同样收键盘，且与内容自己的手势同时进行。
    func keyboardDismissAlso(session: NoteSession) -> some View {
        simultaneousGesture(TapGesture().onEnded { if session.isComposerFocused { session.dismissKeyboard() } })
            .simultaneousGesture(dragDismiss(session))
    }

    func keyboardDismissArea(session: NoteSession) -> some View { modifier(KeyboardDismissAreaModifier(session: session)) }
}
