import SwiftUI

/// shadcn InputGroup：圆角容器 + 起 / 止 addon + 文本框。composer 用 `.xl`（14），min-h 56。
/// `ShInputGroup(radius: .xl) { plus } field: { ShTextarea(…) } end: { mic }`
public struct ShInputGroup<Start: View, Field: View, End: View>: View {
    @Environment(\.colorScheme) private var scheme
    let radius: ShRadius.Kind
    let focused: Bool
    let minHeight: CGFloat
    let start: Start
    let field: Field
    let end: End

    public init(radius: ShRadius.Kind = .xl, focused: Bool = false, minHeight: CGFloat = 56,
                @ViewBuilder start: () -> Start, @ViewBuilder field: () -> Field, @ViewBuilder end: () -> End) {
        self.radius = radius; self.focused = focused; self.minHeight = minHeight
        self.start = start(); self.field = field(); self.end = end()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius.value, style: .continuous)
        HStack(alignment: .bottom, spacing: 0) {
            start
            field.frame(maxWidth: .infinity, alignment: .leading)
            end
        }
        .padding(.horizontal, 4)
        .frame(minHeight: minHeight)
        .background { shape.fill(scheme == .dark ? Color.sh.input.opacity(0.3) : Color.sh.background).shShadow(.xs) }
        .overlay(shape.strokeBorder(focused ? Color.sh.ring : Color.sh.input, lineWidth: 1))
        .overlay { if focused { shape.inset(by: -1.5).strokeBorder(Color.sh.ring.opacity(0.5), lineWidth: 3).transition(.opacity) } }
        .motion(Motion.td.smoothOut(Motion.td.quick), value: focused)
    }
}

public extension ShInputGroup where Start == EmptyView, End == EmptyView {
    init(radius: ShRadius.Kind = .md, focused: Bool = false, minHeight: CGFloat = 44, @ViewBuilder content: () -> Field) {
        self.init(radius: radius, focused: focused, minHeight: minHeight, start: { EmptyView() }, field: content, end: { EmptyView() })
    }
}

/// 输入组里的文本框：17/24、1…5 行向上长、placeholder 用 `mutedForeground`。
/// WP0：SwiftUI `TextField(axis: .vertical)`。WP1/WP2 把 v3 `ComposerField` 的 `UITextView` 桥接（IME / CJK 标记文本 / 选择菜单检测）搬进来。
public struct ShTextarea: View {
    @Binding var text: String
    let placeholder: String
    let lines: ClosedRange<Int>
    let onSubmit: (() -> Void)?
    var focus: FocusState<Bool>.Binding?
    public init(text: Binding<String>, placeholder: String, lines: ClosedRange<Int> = 1...5, focus: FocusState<Bool>.Binding? = nil, onSubmit: (() -> Void)? = nil) {
        self._text = text; self.placeholder = placeholder; self.lines = lines; self.focus = focus; self.onSubmit = onSubmit
    }
    public var body: some View {
        let prompt = Text(placeholder).foregroundStyle(Color.sh.mutedForeground)
        Group {
            if let focus { TextField("", text: $text, prompt: prompt, axis: .vertical).focused(focus) }
            else { TextField("", text: $text, prompt: prompt, axis: .vertical) }
        }
        .lineLimit(lines)
        .font(.custom("Geist-Regular", size: 17, relativeTo: .body))
        .foregroundStyle(Color.sh.foreground)
        .tint(Color.sh.foreground)
        .padding(.horizontal, 8).padding(.vertical, 16)        // 单行时总高 56
        .onSubmit { onSubmit?() }
        .submitLabel(.send)
        .accessibilityLabel(placeholder)
    }
}
