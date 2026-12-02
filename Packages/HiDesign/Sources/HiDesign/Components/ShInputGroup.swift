import SwiftUI
import UIKit
import Observation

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

/// 当前文本输入的选区状态（规格 7.3）：窗口级菜单拖动在「有选区」时不开始。`ShTextarea` 写入，WP3 的识别器读取。
@MainActor @Observable
public final class ShTextSelection {
    public static let shared = ShTextSelection()
    public private(set) var hasSelection = false
    public private(set) var isEditing = false
    func set(selection: Bool? = nil, editing: Bool? = nil) {
        if let selection, selection != hasSelection { hasSelection = selection }
        if let editing, editing != isEditing { isEditing = editing }
    }
}

/// 输入组里的文本框：17/24、1…5 行向上长、placeholder 用 `mutedForeground`。
/// 包住 `UITextView`（IME / CJK 标记文本不被打断：组合态不回写文本、不处理回车；选区写入 `ShTextSelection`）。
/// 有 `onSubmit` 时回车 = 发送（组合态的回车仍是选字）；否则回车换行。
public struct ShTextarea: View {
    @Binding var text: String
    let placeholder: String
    let lines: ClosedRange<Int>
    let onSubmit: (() -> Void)?
    let returnSends: Bool
    var focus: Binding<Bool>?   // 不能用 FocusState：UITextView 不是 SwiftUI 焦点目标，绑定会一直是 false 并在下一次更新时 resign（中文输入被打断）
    public init(text: Binding<String>, placeholder: String, lines: ClosedRange<Int> = 1...5, focus: Binding<Bool>? = nil,
                returnSends: Bool? = nil, onSubmit: (() -> Void)? = nil) {
        self._text = text; self.placeholder = placeholder; self.lines = lines; self.focus = focus; self.onSubmit = onSubmit
        self.returnSends = returnSends ?? (onSubmit != nil)
    }
    public var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder).font(.custom("Geist-Regular", size: 17, relativeTo: .body)).foregroundStyle(Color.sh.mutedForeground)
                    .padding(.horizontal, ShTextView.hInset + 5).padding(.vertical, ShTextView.vInset)
                    .frame(minHeight: ShTextView.lineHeight + 2 * ShTextView.vInset, alignment: .leading)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            ShTextView(text: $text, lines: lines, label: placeholder, returnSends: returnSends, onSubmit: onSubmit,
                       isFocused: focus?.wrappedValue ?? false,
                       setFocus: { focus?.wrappedValue = $0 })
        }
    }
}

struct ShTextView: UIViewRepresentable {
    static let lineHeight: CGFloat = 24
    static let vInset: CGFloat = 16
    static let hInset: CGFloat = 8
    @Binding var text: String
    let lines: ClosedRange<Int>
    let label: String
    let returnSends: Bool
    let onSubmit: (() -> Void)?
    let isFocused: Bool
    let setFocus: (Bool) -> Void

    static func font() -> UIFont {
        let base = UIFont(name: "Geist-Regular", size: 17) ?? .systemFont(ofSize: 17)
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: base, maximumPointSize: 40)
    }
    static func attributes() -> [NSAttributedString.Key: Any] {
        let f = font()
        let ps = NSMutableParagraphStyle()
        let target = lineHeight * f.pointSize / 17
        ps.minimumLineHeight = target; ps.maximumLineHeight = target
        return [.font: f, .foregroundColor: UIColor(Color.sh.foreground), .paragraphStyle: ps,
                .baselineOffset: (target - f.lineHeight) / 2]
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.backgroundColor = .clear
        v.isScrollEnabled = false
        v.textContainerInset = UIEdgeInsets(top: Self.vInset, left: Self.hInset, bottom: Self.vInset, right: Self.hInset)
        v.textContainer.lineFragmentPadding = 5
        v.typingAttributes = Self.attributes()
        v.font = Self.font()
        v.textColor = UIColor(Color.sh.foreground)
        v.tintColor = UIColor(Color.sh.foreground)
        v.returnKeyType = returnSends ? .send : .default
        v.isAccessibilityElement = true
        v.accessibilityLabel = label
        v.delegate = context.coordinator
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        context.coordinator.parent = self
        v.accessibilityLabel = label
        v.returnKeyType = returnSends ? .send : .default
        if v.markedTextRange == nil { v.typingAttributes = Self.attributes() }
        if v.markedTextRange == nil, v.text != text {
            v.attributedText = NSAttributedString(string: text, attributes: Self.attributes())
        }
        let c = context.coordinator
        if isFocused != c.lastFocus {                    // 只在绑定「变化」时驱动第一响应者，避免与用户点按竞争
            c.lastFocus = isFocused
            if isFocused != v.isFirstResponder, isFocused || v.markedTextRange == nil {
                DispatchQueue.main.async { if isFocused { v.becomeFirstResponder() } else if v.markedTextRange == nil { v.resignFirstResponder() } }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView v: UITextView, context: Context) -> CGSize? {
        let w = proposal.width ?? 320
        let content = v.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height
        let per = Self.attributes()[.paragraphStyle].flatMap { ($0 as? NSParagraphStyle)?.minimumLineHeight } ?? Self.lineHeight
        let minH = per * CGFloat(lines.lowerBound) + 2 * Self.vInset
        let maxH = per * CGFloat(lines.upperBound) + 2 * Self.vInset
        let h = min(max(content, minH), maxH)
        let scroll = content > maxH + 0.5
        if v.isScrollEnabled != scroll { DispatchQueue.main.async { v.isScrollEnabled = scroll } }
        return CGSize(width: w, height: h)
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ShTextView
        var lastFocus = false
        init(_ p: ShTextView) { parent = p }

        func textViewDidChange(_ tv: UITextView) {
            // 组合态（拼音 / 注音 / 假名）也回写，使发送按钮及时亮起；真正的文本以 UITextView 为准。
            if parent.text != tv.text { parent.text = tv.text }
        }
        func textViewDidChangeSelection(_ tv: UITextView) {
            ShTextSelection.shared.set(selection: tv.selectedRange.length > 0)
        }
        func textViewDidBeginEditing(_ tv: UITextView) {
            lastFocus = true; parent.setFocus(true); ShTextSelection.shared.set(editing: true)
        }
        func textViewDidEndEditing(_ tv: UITextView) {
            lastFocus = false; parent.setFocus(false); ShTextSelection.shared.set(selection: false, editing: false)
        }
        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText t: String) -> Bool {
            guard t == "\n", parent.returnSends, tv.markedTextRange == nil else { return true }
            parent.onSubmit?()
            return false
        }
    }
}
