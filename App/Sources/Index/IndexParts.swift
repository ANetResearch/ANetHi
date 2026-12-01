import HiDesign
import SwiftUI

// E4（档案）= 便笺的「背面」（design ux-v2 §3.3）：同一根页边线、mono 小标 + Sans 正文、行与行之间折线虚线分隔；不用 ShRow 卡片/分组背景。
// 这里是它的小构件。

/// 虚线分隔（折线）：1px `[3,3]`，`border`。
struct IndexDash: View {
    var body: some View {
        Rectangle().fill(Color.clear).frame(height: 1)
            .overlay {
                GeometryReader { g in
                    Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: g.size.width, y: 0)) }
                        .stroke(Color.sh.border, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .accessibilityHidden(true)
    }
}

/// 一个区段：rail 里放图标（右对齐到 x≤46，不压页边线），内容列从 x=60 开始，标题是 mono 小标。AX 字号下 rail 消失。
struct IndexSection<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dts
    let id: ArchiveSection
    let icon: LucideIcon
    let title: String
    let hint: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if !dts.isAccessibilitySize {
                Icon(icon, size: 14).foregroundStyle(Color.sh.mutedForeground)
                    .frame(width: HiNote.railTrailingX - HiNote.gutter, height: 24, alignment: .trailing)
                    .padding(.leading, HiNote.gutter)
                    .accessibilityHidden(true)
                Color.clear.frame(width: HiNote.contentX - HiNote.railTrailingX, height: 1)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).hi(.stamp).foregroundStyle(Color.sh.foreground)
                    .frame(minHeight: 24, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                if let hint {
                    Text(hint).hi(.margin).foregroundStyle(Color.sh.mutedForeground).padding(.bottom, 4)
                }
                content()
            }
            .padding(.trailing, HiNote.gutter)
            .padding(.leading, dts.isAccessibilitySize ? HiNote.gutter : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
        .id(id)
    }
}

/// 一行：Sans 标签 + mono 值（右）；下方折线分隔（`last` 时不画）。
struct IndexRow<Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var dts
    let label: String
    var value: String?
    var sub: String?
    var last = false
    var dim = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group { if dts.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) { texts; right }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    texts.frame(maxWidth: .infinity, alignment: .leading)
                    right.fixedSize(horizontal: true, vertical: false)
                }
            } }
            .padding(.vertical, 10)
            if !last { IndexDash() }
        }
        .opacity(dim ? 0.5 : 1)
        .accessibilityElement(children: .contain)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).hi(.note).foregroundStyle(Color.sh.foreground)
            if let sub { Text(sub).hi(.margin).foregroundStyle(Color.sh.mutedForeground) }
        }
    }

    private var right: some View {
        HStack(spacing: 8) {
            if let value { Text(value).hi(.margin).foregroundStyle(Color.sh.mutedForeground).multilineTextAlignment(.trailing) }
            trailing()
        }
    }
}

extension IndexRow where Trailing == EmptyView {
    init(label: String, value: String? = nil, sub: String? = nil, last: Bool = false, dim: Bool = false) {
        self.label = label; self.value = value; self.sub = sub; self.last = last; self.dim = dim; self.trailing = { EmptyView() }
    }
}

/// 下划线输入（高级里的字段）：mono 小标 + 单行输入 + 底线。不是 ShInput 的盒子。
struct IndexField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var secure = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
            Group {
                if secure { SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(Color.sh.mutedForeground)) }
                else { TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Color.sh.mutedForeground)) }
            }
            .focused($focused)
            .hi(.margin).foregroundStyle(Color.sh.foreground)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .frame(minHeight: 32)
            Rectangle().fill(focused ? Color.sh.foreground : Color.sh.border).frame(height: 1)
        }
        .padding(.vertical, 6)
        .animation(.linear(duration: 0.12), value: focused)
    }
}
