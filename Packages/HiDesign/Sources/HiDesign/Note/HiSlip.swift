import SwiftUI

/// 条的外框（§2.3 / §4.1）：1px 边框 + `ShRadius.sm` 圆角 + 无填充；标签栏 h24、`muted` 50%、`caption` strong。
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
        .animation(reduce ? nil : Motion.td.smoothOut(Motion.td.medium), value: isCollapsed)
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
        } else {
            bar.accessibilityElement(children: .combine)
        }
    }

    private var labelText: some View {
        let head = Text(verbatim: label).foregroundStyle(Color.sh.foreground)
        let tail = Text(verbatim: sub.map { " · \($0)" } ?? "").foregroundStyle(Color.sh.mutedForeground)
        return Text("\(head)\(tail)")
            .hiType(.caption, strong: true, script: .of(label + (sub ?? "")))
            .lineLimit(dts.isAccessibilitySize ? 3 : 1)
            .truncationMode(.tail)
    }

    @ViewBuilder private var chevron: some View {
        if let isCollapsed {
            Icon(.chevronDown, size: 12).foregroundStyle(Color.sh.mutedForeground)
                .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                .animation(reduce ? nil : Motion.td.smoothOut(Motion.td.medium), value: isCollapsed)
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
