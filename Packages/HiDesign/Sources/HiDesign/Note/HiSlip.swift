import SwiftUI

/// 条的外框（§2.3 / §4.1）：1px 边框 + `ShRadius.sm` 圆角 + 无填充；标签栏 h24、`muted` 50%、mono。
/// `HiSlip` 与 `HiCluster` 共用。内部 API。
struct HiSlipChrome<Content: View, Actions: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var dts
    let label: String
    let sub: String?
    let stamp: HiStampKind?
    let stampFadeAfter: Double?
    /// nil = 标签栏不可点；否则 true = 已折叠（内容隐藏）。
    let isCollapsed: Bool?
    /// 正文是否隐藏（HiCluster 的 chevron 随展开态转动，但正文始终可见）。
    var contentHidden: Bool = false
    let onLabelTap: (() -> Void)?
    let hasActions: Bool
    let content: Content
    let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            labelBar
            if !contentHidden {
                VStack(alignment: .leading, spacing: 8) {
                    content
                    if hasActions { actionRow }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(reduce ? .opacity : .opacity.combined(with: .blurFade(blur: 1, dy: 2)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: HiNote.slipRadius))
        .overlay { RoundedRectangle(cornerRadius: HiNote.slipRadius).strokeBorder(Color.sh.border, lineWidth: 1) }
        .contentShape(RoundedRectangle(cornerRadius: HiNote.slipRadius))
        .animation(reduce ? nil : Motion.smooth, value: isCollapsed)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var labelBar: some View {
        let bar = Group {
            if dts.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    labelText
                    HStack { if let stamp { HiStamp(stamp, fadeAfter: stampFadeAfter) }; Spacer(minLength: 0); chevron }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
            } else {
                HStack(spacing: 8) {
                    labelText
                    Spacer(minLength: 4)
                    if let stamp { HiStamp(stamp, fadeAfter: stampFadeAfter) }
                    chevron
                }
                .padding(.horizontal, 12)
                .frame(minHeight: HiNote.labelBarHeight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sh.muted.opacity(0.5))

        if isCollapsed != nil || onLabelTap != nil {
            bar.contentShape(Rectangle())
                .onTapGesture { onLabelTap?() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityValue(isCollapsed == true ? hiL("Collapsed") : hiL("Expanded"))
                .accessibilityAction { onLabelTap?() }
                .hiSwipeActions()
        } else {
            bar.accessibilityElement(children: .combine)
                .hiSwipeActions()
        }
    }

    private var labelText: some View {
        let head = Text(verbatim: label).foregroundStyle(Color.sh.foreground)
        let tail = Text(verbatim: sub.map { " · \($0)" } ?? "").foregroundStyle(Color.sh.mutedForeground)
        return Text("\(head)\(tail)")
            .hi(.stamp)
            .lineLimit(dts.isAccessibilitySize ? 3 : 1)
            .truncationMode(.tail)
    }

    @ViewBuilder private var chevron: some View {
        if let isCollapsed {
            Icon(.chevronDown, size: 12).foregroundStyle(Color.sh.mutedForeground)
                .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                .animation(reduce ? nil : Motion.smooth, value: isCollapsed)
        }
    }

    private var actionRow: some View {
        Group {
            if dts.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) { actions }
            } else {
                HStack(spacing: 8) { actions }
            }
        }
    }
}

/// 条（slip，§4.1）：mono 标签栏 + 正文区（Sans）+ ≤2 个动作 chip。条内**最多 2 个按钮**，主按钮在安全侧（右）。
public struct HiSlip<Content: View, Actions: View>: View {
    let label: String
    let sub: String?
    let stamp: HiStampKind?
    let stampFadeAfter: Double?
    let collapsed: Binding<Bool>?
    let hasActions: Bool
    let content: Content
    let actions: Actions

    /// - Parameters:
    ///   - collapsed: 非 nil 时，轻点标签栏展开/折叠（高度 spring `Motion.smooth`）。
    ///   - stampFadeAfter: 章落下后淡出的秒数（`SAVED` 用 1.2）。
    public init(label: String, sub: String? = nil, stamp: HiStampKind? = nil, stampFadeAfter: Double? = nil,
                collapsed: Binding<Bool>? = nil,
                @ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.label = label; self.sub = sub; self.stamp = stamp; self.stampFadeAfter = stampFadeAfter
        self.collapsed = collapsed; self.hasActions = true
        self.content = content(); self.actions = actions()
    }

    public var body: some View {
        HiSlipChrome(label: label, sub: sub, stamp: stamp, stampFadeAfter: stampFadeAfter,
                     isCollapsed: collapsed?.wrappedValue, contentHidden: collapsed?.wrappedValue == true,
                     onLabelTap: collapsed.map { b in { b.wrappedValue.toggle() } },
                     hasActions: hasActions, content: content, actions: actions)
    }
}

public extension HiSlip where Actions == EmptyView {
    init(label: String, sub: String? = nil, stamp: HiStampKind? = nil, stampFadeAfter: Double? = nil,
         collapsed: Binding<Bool>? = nil, @ViewBuilder content: () -> Content) {
        self.label = label; self.sub = sub; self.stamp = stamp; self.stampFadeAfter = stampFadeAfter
        self.collapsed = collapsed; self.hasActions = false
        self.content = content(); self.actions = EmptyView()
    }
}
