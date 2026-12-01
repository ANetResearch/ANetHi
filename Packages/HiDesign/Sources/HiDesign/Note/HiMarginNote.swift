import SwiftUI

/// Hi 批注（§5.9）：左缩进 12pt + 1px 竖线，`.hiMargin`，≤2 行（更长 `展开 ▾`）。
/// 轻点 → 内联三联 `接受 / 丢弃 / 再来`；接受或手动改字后「变成你的墨」：竖线 fade out（160ms），字色升为 foreground。
public struct HiMarginNote: View {
    public enum Style: Sendable { case hi, ownInk }

    @Environment(\.accessibilityReduceMotion) private var reduce
    let text: String
    let editable: Bool
    let onAccept: (() -> Void)?
    let onDiscard: (() -> Void)?
    let onRedo: (() -> Void)?
    @State private var style: Style
    @State private var expanded = false
    @State private var truncated = false
    @State private var showActions = false
    @State private var dismissed = false

    public init(_ text: String, style: Style = .hi, editable: Bool = true,
                onAccept: (() -> Void)? = nil, onDiscard: (() -> Void)? = nil, onRedo: (() -> Void)? = nil) {
        self.text = text; self.editable = editable
        self.onAccept = onAccept; self.onDiscard = onDiscard; self.onRedo = onRedo
        _style = State(initialValue: style)
    }

    private var interactive: Bool { editable && style == .hi }

    public var body: some View {
        if !dismissed {
            HStack(alignment: .top, spacing: 0) {
                Rectangle().fill(Color.sh.border).frame(width: 1)
                    .opacity(style == .hi ? 1 : 0)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text)
                        .hi(.margin)
                        .foregroundStyle(style == .hi ? Color.sh.mutedForeground : Color.sh.foreground)
                        .lineLimit(expanded ? nil : 2)
                        .hiDetectTruncation(limit: expanded ? nil : 2, truncated: $truncated)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { if interactive { setActions(!showActions) } }
                    if truncated && !expanded {
                        HiChip(hiL("Expand"), trailingIcon: .chevronDown, style: .plain) {
                            withAnimation(reduce ? nil : Motion.smooth) { expanded = true }
                        }
                    }
                    if showActions && interactive {
                        HStack(spacing: 8) {
                            HiChip(hiL("Accept"), icon: .check) { accept() }
                            HiChip(hiL("Discard"), icon: .x) { discard() }
                            HiChip(hiL("Redo"), icon: .refreshCw) { onRedo?(); setActions(false) }
                        }
                        .transition(reduce ? .opacity : .blurFade(blur: 1, dy: 3))
                    }
                }
                .padding(.leading, HiNote.annotationInset)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(hiL("Hi's note: ") + text)
            .modifier(NoteActions(enabled: interactive, accept: accept, discard: discard,
                                  redo: { onRedo?(); setActions(false) }))
        }
    }

    private func setActions(_ on: Bool) {
        withAnimation(reduce ? nil : Motion.smooth) { showActions = on }
    }

    private func accept() {
        withAnimation(.easeOut(duration: 0.16)) { style = .ownInk; showActions = false }
        onAccept?()
    }

    private func discard() {
        withAnimation(reduce ? .linear(duration: 0.12) : Motion.smoothOut(Motion.fast)) { dismissed = true }
        onDiscard?()
    }
}

private struct NoteActions: ViewModifier {
    let enabled: Bool
    let accept: () -> Void
    let discard: () -> Void
    let redo: () -> Void
    func body(content: Content) -> some View {
        if enabled {
            content
                .accessibilityAction(named: Text(hiL("Accept")), accept)
                .accessibilityAction(named: Text(hiL("Discard")), discard)
                .accessibilityAction(named: Text(hiL("Redo")), redo)
        } else {
            content
        }
    }
}
