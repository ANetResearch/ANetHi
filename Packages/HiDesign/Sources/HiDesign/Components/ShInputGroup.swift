import SwiftUI
import UIKit
import Observation
import OSLog

/// addon 对齐（shadcn InputGroup）：`.inline` = 与文本同一行（起 / 止）；`.blockEnd` = 文本在上、addon 单独一行在下。
public enum ShAddonAlign: Sendable { case inline, blockEnd }

/// 三个子视图（起 addon、文本、止 addon，可选第四个：中间的 addon）按固定顺序放进来，只在布局里换位置：这样文本框的视图身份在 inline <-> blockEnd
/// 之间不变（`if expanded { A } else { B }` 会重建 UITextView 并丢第一响应者）。中间 addon（意图规格 §9 的模式词）只在 `.blockEnd` 那一行里出现：
/// 夹在起 / 止 addon 之间、靠左，宽度只取剩下的空间；`.inline` 里不占位。
struct ShInputGroupLayout: Layout {
    var align: ShAddonAlign
    var minHeight: CGFloat
    var addonRow: CGFloat = 44
    var inset: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 320
        return CGSize(width: w, height: plan(width: w, subviews).height)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = plan(width: b.width, subviews)
        let s = subviews[0].sizeThatFits(.unspecified), e = subviews[2].sizeThatFits(.unspecified)
        subviews[1].place(at: CGPoint(x: b.minX + p.fieldX, y: b.minY), anchor: .topLeading, proposal: .init(width: p.fieldW, height: p.fieldH))
        let hasMid = subviews.count > 3
        switch align {
        case .inline:
            subviews[0].place(at: CGPoint(x: b.minX, y: b.maxY - inset), anchor: .bottomLeading, proposal: .unspecified)
            subviews[2].place(at: CGPoint(x: b.maxX, y: b.maxY - inset), anchor: .bottomTrailing, proposal: .unspecified)
            // Hidden here (opacity 0), but placed where the block-end row would put it, at its real size: when the group expands the
            // mode word fades in on that row instead of sliding in from a zero-width, one-letter-per-line frame.
            if hasMid {
                subviews[3].place(at: CGPoint(x: b.minX + s.width, y: b.maxY - addonRow / 2 - 2), anchor: .leading,
                                  proposal: .init(width: max(0, b.width - s.width - e.width), height: nil))
            }
        case .blockEnd:
            let cy = b.maxY - addonRow / 2 - 2
            subviews[0].place(at: CGPoint(x: b.minX, y: cy), anchor: .leading, proposal: .unspecified)
            subviews[2].place(at: CGPoint(x: b.maxX, y: cy), anchor: .trailing, proposal: .unspecified)
            if hasMid {
                subviews[3].place(at: CGPoint(x: b.minX + s.width, y: cy), anchor: .leading, proposal: .init(width: max(0, b.width - s.width - e.width), height: nil))
            }
        }
    }

    private struct Plan { var fieldX: CGFloat, fieldW: CGFloat, fieldH: CGFloat, height: CGFloat }
    private func plan(width w: CGFloat, _ subviews: Subviews) -> Plan {
        let s = subviews[0].sizeThatFits(.unspecified), e = subviews[2].sizeThatFits(.unspecified)
        switch align {
        case .inline:
            let fw = max(0, w - s.width - e.width)
            let f = subviews[1].sizeThatFits(.init(width: fw, height: nil))
            return Plan(fieldX: s.width, fieldW: fw, fieldH: f.height, height: max(minHeight, f.height, s.height + 2 * inset, e.height + 2 * inset))
        case .blockEnd:
            let f = subviews[1].sizeThatFits(.init(width: w, height: nil))
            return Plan(fieldX: 0, fieldW: w, fieldH: f.height, height: f.height + addonRow + 4)
        }
    }
}

/// shadcn InputGroup：圆角容器 + 起 / 止 addon + 文本框。composer 用 `.xl`（14），min-h 56。
/// `ShInputGroup(radius: .xl) { plus } field: { ShTextarea(…) } end: { mic }`；`addon: .blockEnd` 时 addon 落到文本下面一行。
public struct ShInputGroup<Start: View, Middle: View, Field: View, End: View>: View {
    @Environment(\.colorScheme) private var scheme
    let radius: ShRadius.Kind
    let focused: Bool
    let minHeight: CGFloat
    let addon: ShAddonAlign
    let start: Start
    let middle: Middle?
    let field: Field
    let end: End

    public init(radius: ShRadius.Kind = .xl, focused: Bool = false, minHeight: CGFloat = 56, addon: ShAddonAlign = .inline,
                @ViewBuilder start: () -> Start, @ViewBuilder middle: () -> Middle, @ViewBuilder field: () -> Field, @ViewBuilder end: () -> End) {
        self.radius = radius; self.focused = focused; self.minHeight = minHeight; self.addon = addon
        self.start = start(); self.middle = middle(); self.field = field(); self.end = end()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius.value, style: .continuous)
        ShInputGroupLayout(align: addon, minHeight: minHeight) {
            // addon 压在文本框上面：挂在 addon 上的叠层（下拉菜单向上开时盖住输入区）不能被 UITextView 画在上面。
            start.zIndex(1)
            field
            end.zIndex(1)
            if let middle {
                middle.zIndex(1)
                    .opacity(addon == .blockEnd ? 1 : 0)
                    .allowsHitTesting(addon == .blockEnd)
                    .accessibilityHidden(addon != .blockEnd)
            }
        }
        .padding(.horizontal, 4)
        .background { shape.fill(scheme == .dark ? Color.sh.input.opacity(0.3) : Color.sh.background).shShadow(.xs) }
        .overlay {
            // The focus ring switches with focus, without an animation of its own: focus comes right before the keyboard moves the
            // group, and a layer under a SwiftUI animation is not carried by the keyboard's: the ring (and with the old subtree
            // focus-keyed `.motion` the whole box) was drawn at its end position, 300 pt ahead of the field (doc 32, motion a).
            shape.strokeBorder(Color.sh.input, lineWidth: 1)
            shape.strokeBorder(Color.sh.ring, lineWidth: 1).opacity(focused ? 1 : 0)
            shape.inset(by: -1.5).strokeBorder(Color.sh.ring.opacity(0.5), lineWidth: 3).opacity(focused ? 1 : 0)
        }
        // No animation of its own for inline <-> blockEnd: the caller owns it (Home grows with a native spring when the first character
        // arrives, never inside the keyboard's move; a 250 ms curve here put the expansion on a second clock).
    }
}

public extension ShInputGroup where Start == EmptyView, Middle == EmptyView, End == EmptyView {
    init(radius: ShRadius.Kind = .md, focused: Bool = false, minHeight: CGFloat = 44, @ViewBuilder content: () -> Field) {
        self.init(radius: radius, focused: focused, minHeight: minHeight, start: { EmptyView() }, middle: { EmptyView() }, field: content, end: { EmptyView() })
    }
}

public extension ShInputGroup where Middle == EmptyView {
    init(radius: ShRadius.Kind = .xl, focused: Bool = false, minHeight: CGFloat = 56, addon: ShAddonAlign = .inline,
         @ViewBuilder start: () -> Start, @ViewBuilder field: () -> Field, @ViewBuilder end: () -> End) {
        self.init(radius: radius, focused: focused, minHeight: minHeight, addon: addon, start: start, middle: { EmptyView() }, field: field, end: end)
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
/// 让外部（发送动作）在组合态里先提交标记文本：`ShTextView` 在 `makeUIView` 里装上 `commit`。
@MainActor public final class ShTextHandle {
    public init() {}
    public var commit: () -> Void = {}
}

#if DEBUG
enum ImeLog {
    static let logger = Logger(subsystem: "chat.anet.hi", category: "ime")
    static func log(_ s: @autoclosure () -> String) { let m = s(); logger.notice("\(m, privacy: .public)") }
}
#endif

public struct ShTextarea: View {
    @Binding var text: String
    let placeholder: String
    let lines: ClosedRange<Int>
    let onSubmit: (() -> Void)?
    let returnSends: Bool
    var isComposing: Binding<Bool>?
    var handle: ShTextHandle?
    @State private var composing = false
    @State private var markedTick = 0     // 组合中 draft 不变，用它让 SwiftUI 重新量高度
    var focus: Binding<Bool>?   // 不能用 SwiftUI 的焦点状态绑定：UITextView 不是 SwiftUI 焦点目标，绑定会一直是 false 并在下一次更新时 resign（中文输入被打断）
    public init(text: Binding<String>, placeholder: String, lines: ClosedRange<Int> = 1...5, focus: Binding<Bool>? = nil,
                returnSends: Bool? = nil, isComposing: Binding<Bool>? = nil, handle: ShTextHandle? = nil, onSubmit: (() -> Void)? = nil) {
        self.isComposing = isComposing; self.handle = handle
        self._text = text; self.placeholder = placeholder; self.lines = lines; self.focus = focus; self.onSubmit = onSubmit
        self.returnSends = returnSends ?? (onSubmit != nil)
    }
    public var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty && !composing {
                Text(verbatim: placeholder).hiType(.body, script: .of(placeholder), field: true).foregroundStyle(Color.sh.mutedForeground)
                    .padding(.horizontal, ShTextView.hInset + 5).padding(.vertical, ShTextView.vInset)
                    .frame(minHeight: ShTextView.lineHeight + 2 * ShTextView.vInset, alignment: .leading)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    // Gone with the first character, back when the field empties: never cross-faded with typed text (the composer's
                    // own grow animation used to fade it out over 350 ms under the first letter).
                    .transition(.identity)
            }
            ShTextView(text: $text, lines: lines, label: placeholder, returnSends: returnSends, onSubmit: onSubmit,
                       isFocused: focus?.wrappedValue ?? false,
                       setFocus: { v in
                           #if DEBUG
                           ImeLog.log("focus binding write \(v)")
                           #endif
                           focus?.wrappedValue = v
                       },
                       setComposing: { v in
                           if composing != v { composing = v }
                           if v { markedTick &+= 1 }
                           if let b = isComposing, b.wrappedValue != v { b.wrappedValue = v }
                       },
                       handle: handle, tick: markedTick)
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
    let setComposing: (Bool) -> Void
    let handle: ShTextHandle?
    var tick = 0

    /// `body` with the PingFang cascade, field box 24 (doc 35: the composer keeps its box in both scripts so the pill never jumps
    /// on the first Chinese character), capped at AX3 (40 pt). `script`: the variant for the text in the field. Once the text has Han
    /// (`HiScript.of`), the CJK variant sets `HiFont.hanPunctuation` (curly quotes, ellipsis, em dash, middle dot) from PingFang, as
    /// everywhere else in the app; otherwise the Latin variant keeps Geist's. Both are Geist at the same size with the same metrics,
    /// so the line box, the baseline, the caret and marked text do not move when the field switches.
    static func font(_ script: HiScript = .latin) -> UIFont {
        let latin = UIFontMetrics(forTextStyle: HiType.body.uiTextStyle).scaledFont(for: HiFont.ui(.body), maximumPointSize: 40)
        guard script == .cjk else { return latin }
        // The CJK variant's descriptor (cascade and coverage) at the Latin font's scaled size: the same point size by construction.
        return UIFont(descriptor: HiFont.ui(.body, script: .cjk).fontDescriptor, size: latin.pointSize)
    }
    static func attributes(_ script: HiScript = .latin) -> [NSAttributedString.Key: Any] {
        let f = font(script)
        let latin = script == .latin ? f : font(.latin)
        let ps = NSMutableParagraphStyle()
        let target = lineHeight * latin.pointSize / 17
        ps.minimumLineHeight = target; ps.maximumLineHeight = target
        // Box and baseline from the Latin font in both variants: one line geometry whatever the script.
        return [.font: f, .foregroundColor: UIColor(Color.sh.foreground), .paragraphStyle: ps,
                .baselineOffset: (target - latin.lineHeight) / 2]
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.backgroundColor = .clear
        v.isScrollEnabled = false
        v.textContainerInset = UIEdgeInsets(top: Self.vInset, left: Self.hInset, bottom: Self.vInset, right: Self.hInset)
        v.textContainer.lineFragmentPadding = 5
        v.typingAttributes = Self.attributes(context.coordinator.script)
        v.font = Self.font(context.coordinator.script)
        v.textColor = UIColor(Color.sh.foreground)
        v.tintColor = UIColor(Color.sh.foreground)
        v.returnKeyType = returnSends ? .send : .default
        v.isAccessibilityElement = true
        v.accessibilityLabel = label
        v.delegate = context.coordinator
        handle?.commit = { [weak v, weak c = context.coordinator] in
            guard let v, let c, v.markedTextRange != nil else { return }
            v.unmarkText()
            c.publish(v)
            c.restyle(v)
        }
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        context.coordinator.parent = self
        v.accessibilityLabel = label
        v.returnKeyType = returnSends ? .send : .default
        let c = context.coordinator
        if v.markedTextRange == nil, v.text != text {
            c.script = HiScript.of(text)
            v.attributedText = NSAttributedString(string: text, attributes: Self.attributes(c.script))
        }
        if v.markedTextRange == nil {
            c.restyle(v)
            v.typingAttributes = Self.attributes(c.script)
        }
        if isFocused != c.lastFocus {                    // 只在绑定「变化」时驱动第一响应者，避免与用户点按竞争
            c.lastFocus = isFocused
            #if DEBUG
            ImeLog.log("updateUIView focus binding=\(isFocused) first=\(v.isFirstResponder) marked=\(v.markedTextRange != nil) -> \(isFocused != v.isFirstResponder ? (isFocused || v.markedTextRange == nil ? "drive responder" : "skip resign (marked)") : "no-op (already)")")
            #endif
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
        /// The font variant the text is set in (`ShTextView.font(_:)`).
        var script: HiScript = .latin
        init(_ p: ShTextView) { parent = p }

        /// Sets the whole text in the variant its script calls for, when that changed (a first Han character, the last one deleted).
        /// Never while text is marked: a pinyin syllable being composed is left alone and the switch happens when it is committed.
        /// Only the font changes (attributes, not characters): the selection, the caret and the line box stay as they are.
        func restyle(_ tv: UITextView) {
            guard tv.markedTextRange == nil else { return }
            let s = HiScript.of(tv.text)
            guard s != script else { return }
            script = s
            let a = ShTextView.attributes(s)
            tv.typingAttributes = a
            let storage = tv.textStorage
            guard storage.length > 0 else { return }
            let selection = tv.selectedRange
            storage.beginEditing()
            storage.addAttributes(a, range: NSRange(location: 0, length: storage.length))
            storage.endEditing()
            if tv.selectedRange != selection { tv.selectedRange = selection }
        }

        /// 只在提交（无标记文本）时回写；组合态只通知 `isComposing`（规格 10.1 项 3）。
        func publish(_ tv: UITextView) {
            if parent.text != tv.text { parent.text = tv.text }
            parent.setComposing(false)
        }
        func textViewDidChange(_ tv: UITextView) {
            let marked = tv.markedTextRange != nil
            #if DEBUG
            ImeLog.log("didChange marked=\(marked) len=\(tv.text.count)")
            #endif
            if marked { parent.setComposing(true) } else { publish(tv); restyle(tv) }
        }
        func textViewDidChangeSelection(_ tv: UITextView) {
            ShTextSelection.shared.set(selection: tv.selectedRange.length > 0)
        }
        func textViewDidBeginEditing(_ tv: UITextView) {
            #if DEBUG
            ImeLog.log("didBeginEditing")
            #endif
            lastFocus = true; parent.setFocus(true); ShTextSelection.shared.set(editing: true)
        }
        func textViewDidEndEditing(_ tv: UITextView) {
            #if DEBUG
            ImeLog.log("didEndEditing marked=\(tv.markedTextRange != nil)")
            #endif
            publish(tv)    // 失焦时提交的组合文本不能丢
            restyle(tv)
            lastFocus = false; parent.setFocus(false); ShTextSelection.shared.set(selection: false, editing: false)
        }
        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText t: String) -> Bool {
            guard t == "\n", parent.returnSends, tv.markedTextRange == nil else { return true }
            parent.onSubmit?()
            return false
        }
    }
}
