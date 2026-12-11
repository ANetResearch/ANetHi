import SwiftUI

public enum ShToggleVariant: Sendable { case `default`, outline }
public enum ShToggleSize: Sendable { case sm, `default`; var height: CGFloat { self == .sm ? 32 : 36 } }

/// shadcn ToggleGroup（单选）：连体、`outline` 带边框、选中 `accent` + 字重 500。每段热区 44。
/// When the labels do not fit side by side at their full width (large Dynamic Type sizes, long translations), the segments stack
/// into one column instead of truncating: same segments, same selection, a horizontal rule between rows.
public struct ShToggleGroup<T: Hashable>: View {
    @Binding var selection: T
    let items: [(T, String, LucideIcon?)]
    let variant: ShToggleVariant
    let size: ShToggleSize
    public init(selection: Binding<T>, items: [(T, String, LucideIcon?)], variant: ShToggleVariant = .outline, size: ShToggleSize = .sm) {
        self._selection = selection; self.items = items; self.variant = variant; self.size = size
    }
    @Namespace private var ns
    public var body: some View {
        ShToggleGroupLayout(variant: variant, size: size, count: items.count) { i, rowHeight in
            let it = items[i]
            // The stacked copy is measured beside the row copy (ViewThatFits): only the row copy joins the sliding selection.
            segment(label: it.1, icon: it.2, on: it.0 == selection, ns: rowHeight == nil ? ns : nil, minHeight: rowHeight ?? 44) {
                guard it.0 != selection else { return }
                Haptics.select()
                Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { selection = it.0 }
            }
        }
    }
}

/// 多选版（`Set`）：Trust 的 scope 等。
public struct ShToggleGroupMulti<T: Hashable>: View {
    @Binding var selection: Set<T>
    let items: [(T, String, LucideIcon?)]
    let variant: ShToggleVariant
    let size: ShToggleSize
    public init(selection: Binding<Set<T>>, items: [(T, String, LucideIcon?)], variant: ShToggleVariant = .outline, size: ShToggleSize = .sm) {
        self._selection = selection; self.items = items; self.variant = variant; self.size = size
    }
    public var body: some View {
        ShToggleGroupLayout(variant: variant, size: size, count: items.count) { i, rowHeight in
            let it = items[i]
            segment(label: it.1, icon: it.2, on: selection.contains(it.0), ns: nil, minHeight: rowHeight ?? 44) {
                Haptics.select()
                Motion.animate(Motion.td.smoothOut(Motion.td.fast)) {
                    if selection.contains(it.0) { selection.remove(it.0) } else { selection.insert(it.0) }
                }
            }
        }
    }
}

private func segment(label: String, icon: LucideIcon?, on: Bool, ns: Namespace.ID?, minHeight: CGFloat = 44,
                     action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 6) {
            if let icon { Icon(icon, size: 16) }
            Text(label).lineLimit(1)
        }
        .hiType(.callout, strong: on)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .foregroundStyle(on ? Color.sh.accentForeground : Color.sh.foreground)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background {
            if on {
                if let ns { Color.sh.accent.matchedGeometryEffect(id: "toggle-sel", in: ns) }      // Tabs sliding 16
                else { Color.sh.accent }
            }
        }
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
}

private struct ShToggleGroupLayout<Seg: View>: View {
    let variant: ShToggleVariant
    let size: ShToggleSize
    let count: Int
    /// (index, row height): the height is set for the one-column copy only (each row is a full segment), nil in the row.
    @ViewBuilder let seg: (Int, CGFloat?) -> Seg
    @Environment(\.dynamicTypeSize) private var dts
    init(variant: ShToggleVariant, size: ShToggleSize, count: Int, @ViewBuilder seg: @escaping (Int, CGFloat?) -> Seg) {
        self.variant = variant; self.size = size; self.count = count; self.seg = seg
    }
    /// 视觉 32 / 36（随 callout 的 Dynamic Type 曲线放大，封顶 AX3，文字不被裁）；每段热区向上下扩到 44
    private var height: CGFloat { HiFont.scaled(size.height, .callout, at: min(dts, .accessibility3)) }

    var body: some View {
        // A segment's ideal width is its whole label on one line, so the row is chosen only when every label fits in full.
        ViewThatFits(in: .horizontal) {
            row
            column
        }
    }

    private var row: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                if i > 0 && variant == .outline { Rectangle().fill(Color.sh.input).frame(width: 1) }
                seg(i, nil)
            }
        }
        .frame(height: height)
        .framed(variant)
    }

    private var column: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                if i > 0 && variant == .outline { Rectangle().fill(Color.sh.input).frame(height: 1) }
                seg(i, max(44, height))
            }
        }
        .framed(variant)
    }
}

private extension View {
    func framed(_ variant: ShToggleVariant) -> some View {
        let shape = RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous)
        return clipShape(shape)
            .overlay { if variant == .outline { shape.strokeBorder(Color.sh.input, lineWidth: 1) } }
            .frame(minHeight: 44)
    }
}
