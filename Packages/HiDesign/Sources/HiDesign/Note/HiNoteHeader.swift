import SwiftUI

/// 页眉（§5.1）：smile logo（brand 红，唯一常驻红色）+ `ANET HI` mono + `待办 N` chip + search + ellipsis；
/// 下沿两条「下层便笺边缘」（装饰：3pt 高 × 2，各缩进 6pt，0.5pt `border` 描边），暗示「下面是一叠」。
/// 滚动后（`scrolled`）背景为系统 bar 材质、边缘线隐藏；减弱透明度时自动变实色。**永不显示**离线/未配对/无模型状态。
public struct HiNoteHeader: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let pending: Int
    let searching: Bool
    let scrolled: Bool
    let onLogo: () -> Void
    let onLogoLongPress: (() -> Void)?
    let onPending: (() -> Void)?
    let onSearch: () -> Void
    let onMore: () -> Void

    public init(pending: Int, searching: Bool = false, scrolled: Bool = false,
                onLogo: @escaping () -> Void, onLogoLongPress: (() -> Void)? = nil, onPending: (() -> Void)? = nil,
                onSearch: @escaping () -> Void, onMore: @escaping () -> Void) {
        self.pending = pending; self.searching = searching; self.scrolled = scrolled
        self.onLogo = onLogo; self.onLogoLongPress = onLogoLongPress; self.onPending = onPending
        self.onSearch = onSearch; self.onMore = onMore
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                logo
                Text(searching ? hiL("Search") : hiL("ANET HI")).hi(.stamp).textCase(.uppercase)
                    .foregroundStyle(Color.sh.foreground).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if pending > 0 {
                    HiChip(hiL("Waiting \(pending)"), caps: true) { onPending?() }
                }
                iconButton(label: searching ? hiL("Close search") : hiL("Open search"), action: onSearch) {
                    MorphIcon(searching ? .x : .search, size: 20)
                }
                iconButton(label: hiL("More options"), action: onMore) { Icon(.ellipsis, size: 20) }
            }
            .padding(.horizontal, 4)
            .frame(minHeight: HiNote.minHit)
            edges
        }
        .background {
            if scrolled {
                // 材质一直延伸到状态栏之上，滚动内容不会在状态栏区域透出。
                if reduceTransparency { Color.sh.background.ignoresSafeArea(edges: .top) }
                else { Rectangle().fill(.bar).ignoresSafeArea(edges: .top) }
            } else { Color.clear }
        }
        .overlay(alignment: .bottom) {
            if scrolled && reduceTransparency { Rectangle().fill(Color.sh.border).frame(height: 1) }
        }
    }

    private var logo: some View {
        Icon(.smile, size: 24)
            .foregroundStyle(Color.sh.brand)
            .frame(width: HiNote.minHit, height: HiNote.minHit)
            .contentShape(Rectangle())
            .onTapGesture { onLogo() }
            .onLongPressGesture(minimumDuration: 0.5) { HiHaptics.impactLight(); onLogoLongPress?() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(hiL("ANet Hi, jump to latest"))
            .accessibilityHint(hiL("Long press to open the profile"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onLogo() }
            .accessibilityAction(named: Text(hiL("Open the profile"))) { onLogoLongPress?() }
    }

    private func iconButton<L: View>(label: String, action: @escaping () -> Void, @ViewBuilder icon: () -> L) -> some View {
        Button(action: action) {
            icon().frame(width: HiNote.minHit, height: HiNote.minHit).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.sh.foreground)
        .accessibilityLabel(label)
    }

    /// 两条下层便笺边缘（装饰）。
    @ViewBuilder private var edges: some View {
        if !scrolled {
            VStack(spacing: 0) {
                edge(inset: 6)
                edge(inset: 12)
            }
            .accessibilityHidden(true)
        }
    }

    private func edge(inset: CGFloat) -> some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
            .strokeBorder(Color.sh.border, lineWidth: 0.5)
            .frame(height: 3)
            .padding(.horizontal, inset)
    }
}
