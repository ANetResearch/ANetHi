import SwiftUI

/// 图表揭示的重放计数（点按图表 +1）；图表读它来重新播放首次绘制（规格 2.8）。
private struct HiChartReplayKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues { var hiChartReplay: Int { get { self[HiChartReplayKey.self] } set { self[HiChartReplayKey.self] = newValue } } }

/// 用 `TimelineView` 驱动 `Canvas` 的揭示：`progress` 0 → 1（500 ms smooth-out），结束后停止刷新。减弱动效：一开始就是 1。
/// `duration` 默认 `HiChartTokens.reveal`；`total` 允许把行错开时间算进去（返回的是原始线性时间 0…1 的缓动值）。
struct HiReveal<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.hiChartReplay) private var replay
    var duration: Double = HiChartTokens.reveal
    @ViewBuilder let content: (_ progress: Double, _ elapsed: Double) -> Content
    @State private var start = Date()
    @State private var done = false

    var body: some View {
        if reduce { content(1, duration * 4) }
        else {
            TimelineView(.animation(paused: done)) { ctx in
                let e = ctx.date.timeIntervalSince(start)
                let raw = min(1, max(0, e / duration))
                content(HiBezierEase.smoothOut.value(raw), e)
                    .onChange(of: raw >= 1) { _, d in if d { done = true } }
            }
            .onChange(of: replay) { _, _ in start = Date(); done = false }
        }
    }
}

public enum HiChartState: Equatable, Sendable {
    case ready
    case loading
    /// 空：画网格骨架（40 % 墨色）+ 一句 muted 的话放在副标题位。
    case empty(String)
}

/// lieflat 四件套：标题（结论，16/22 600）、副标题（图例，13 muted，" · " 分隔）、图、来源线（Geist Mono 11 大写 +0.08em）。
/// 可选「以表格显示」：传入 `table` 后，卡片右上角出现 ghost 小按钮（`table-2 ↔ chart-no-axes-column` 变形），在图与 `ShTable` 之间切换。
/// 点按图表重放揭示动画。
public struct HiChartCard<Chart: View, Table: View>: View {
    let title: String
    let subtitle: String?
    let source: String
    let state: HiChartState
    let tableLabel: String
    let chartLabel: String
    let chart: Chart
    let table: Table?
    @State private var showTable = false
    @State private var replay = 0

    public init(title: String, subtitle: String? = nil, source: String, state: HiChartState = .ready,
                tableLabel: String = "Show as table", chartLabel: String = "Show as chart",
                @ViewBuilder chart: () -> Chart, @ViewBuilder table: () -> Table) {
        self.title = title; self.subtitle = subtitle; self.source = source; self.state = state
        self.tableLabel = tableLabel; self.chartLabel = chartLabel
        self.chart = chart(); self.table = table()
    }
    fileprivate init(noTable title: String, subtitle: String?, source: String, state: HiChartState, chart: Chart) {
        self.title = title; self.subtitle = subtitle; self.source = source; self.state = state
        self.tableLabel = ""; self.chartLabel = ""; self.chart = chart; self.table = nil
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Title (`body` strong) over the subtitle (`caption`): the type scale's stack gap.
            HiTextStack(.body, above: .caption) {
                HStack(alignment: .center, spacing: 8) {
                    Text(verbatim: title).hiType(.body, strong: true, script: .of(title)).foregroundStyle(Color.sh.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if table != nil, state == .ready {
                        ShButton(variant: .ghost, size: .iconSm) {
                            Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { showTable.toggle() }
                        } label: {
                            MorphIcon(showTable ? .chartNoAxesColumn : .table2, size: 16).foregroundStyle(Color.sh.mutedForeground)
                        }
                        .accessibilityLabel(showTable ? chartLabel : tableLabel)
                        .padding(.vertical, -6)                       // 命中区 44，布局行高不被撑开
                    }
                }
                if case .empty(let line) = state { HiText(line, .caption) }
                else if let subtitle { HiText(subtitle, .caption) }
            }
            Group {
                switch state {
                case .ready:
                    if showTable, let table { table.transition(.blurFade(blur: Motion.td.blur2, dy: 4)) }
                    else {
                        chart
                            .environment(\.hiChartReplay, replay)
                            .contentShape(.rect)
                            .onTapGesture { replay += 1 }
                            .transition(.blurFade(blur: Motion.td.blur2, dy: 4))
                    }
                case .loading: HiChartSkeleton()
                case .empty: HiChartSkeleton(grid: true)
                }
            }
            .padding(.vertical, 8)
            HiText(source, .caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title + (subtitle.map { ", " + $0 } ?? ""))
    }
}

public extension HiChartCard where Table == EmptyView {
    init(title: String, subtitle: String? = nil, source: String, state: HiChartState = .ready, @ViewBuilder chart: () -> Chart) {
        self.init(noTable: title, subtitle: subtitle, source: source, state: state, chart: chart())
    }
}

/// 空 / 载入态：水平网格骨架（40 % 墨色）；载入时叠一层 `ShSkeleton`（Skeleton reveal 14）。
struct HiChartSkeleton: View {
    var grid = false
    var body: some View {
        ZStack {
            Canvas { ctx, size in
                for k in 0...2 {
                    var g = Path(); let y = size.height * CGFloat(k) / 2
                    g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(g, with: .color(HiChartTokens.ladder(0).opacity(0.4)), lineWidth: HiChartTokens.grid)
                }
            }
            if !grid { ShSkeleton(height: 96, radius: ShRadius.md).opacity(0.6) }
        }
        .frame(height: 96)
        .accessibilityHidden(true)
    }
}
