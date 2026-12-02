import SwiftUI

/// UX v3 §5.1：无边框输入行。`composer` 22 pt，占位符 `mutedForeground`；最多 6 行再滚动；光标与文字同墨色。
/// 回车：`returnSends` 为真时回车 = 发送当前意图（输入法组合态的回车不产生 "\n"，不会误触发）；否则回车换行，箭头发送。
public struct ComposerField: View {
    @Binding var text: String
    let placeholder: String
    let a11yLabel: String
    let returnSends: Bool
    var focus: FocusState<Bool>.Binding
    let onSend: () -> Void

    @State private var suppressNewline = false

    public init(text: Binding<String>, placeholder: String, a11yLabel: String, returnSends: Bool,
                focus: FocusState<Bool>.Binding, onSend: @escaping () -> Void) {
        self._text = text; self.placeholder = placeholder; self.a11yLabel = a11yLabel
        self.returnSends = returnSends; self.focus = focus; self.onSend = onSend
    }

    public var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Color.sh.mutedForeground), axis: .vertical)
            .conversationText(.composer, ink: 1.0)
            .tint(Color.sh.foreground)
            .lineLimit(1...6)
            .padding(.bottom, 6)
            .focused(focus)
            .submitLabel(returnSends ? .send : .return)
            .onSubmit {
                if returnSends { onSend() } else { suppressNewline = true; text += "\n"; focus.wrappedValue = true }
            }
            .onChange(of: text) { old, new in
                if suppressNewline { suppressNewline = false; return }
                // 纵向 TextField 的回车有时直接插入 "\n"：恰好多了一个结尾换行 = 一次回车。
                if returnSends, new.count == old.count + 1, new.hasSuffix("\n"), new.dropLast() == old[...] {
                    text = String(new.dropLast())
                    onSend()
                }
            }
            .accessibilityLabel(a11yLabel)
    }
}
