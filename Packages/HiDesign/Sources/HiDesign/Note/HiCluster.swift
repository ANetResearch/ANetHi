import SwiftUI

/// STACK 折叠簇（§4.1 / §5.6）：同种类（截图/语音/照片）≥3 条且相邻 ≤10 分钟折叠成一条：
/// `STACK · 3 张截图 10:30–10:34` + 缩略图并列（最多 4），轻点原位展开（`expanded`）。
public struct HiCluster: View {
    @Environment(\.dynamicTypeSize) private var dts
    let title: String
    let thumbs: [Image]
    let range: String
    @Binding var expanded: Bool

    public init(title: String, thumbs: [Image], range: String, expanded: Binding<Bool>) {
        self.title = title; self.thumbs = thumbs; self.range = range; self._expanded = expanded
    }

    private var shown: [Image] { expanded ? thumbs : Array(thumbs.prefix(4)) }
    private var overflow: Int { expanded ? 0 : max(0, thumbs.count - 4) }
    private var side: CGFloat { dts.isAccessibilitySize ? 120 : 56 }

    public var body: some View {
        HiSlipChrome(label: hiL("STACK"), sub: title + " " + range, stamp: nil, stampFadeAfter: nil,
                     isCollapsed: !expanded, contentHidden: false,
                     onLabelTap: { toggle() }, hasActions: false,
                     content: grid, actions: EmptyView())
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: side, maximum: side), spacing: 6, alignment: .leading)],
                  alignment: .leading, spacing: 6) {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, img in
                img.resizable().scaledToFill()
                    .frame(width: side, height: side).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.sh.border, lineWidth: 1) }
                    .overlay {
                        if overflow > 0 && i == shown.count - 1 {
                            ZStack {
                                RoundedRectangle(cornerRadius: 4).fill(Color.sh.background.opacity(0.7))
                                Text("+\(overflow)").hi(.time).foregroundStyle(Color.sh.foreground)
                            }
                        }
                    }
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
    }

    private func toggle() { expanded.toggle() }
}
