import SwiftUI

/// 选中一行时的提示（长按选择，钉住 2 s 后淡出；规格 2.8）。
@MainActor
final class HiPinnedSelection: ObservableObject {
    @Published var index: Int?
    private var task: Task<Void, Never>?
    func select(_ i: Int?) {
        task?.cancel()
        if let i { if index != i { Haptics.select() }; index = i }
        else { task = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { index = nil } } }
    }
}

/// Rung Bars F1：一根横条 = 若干「梯级」（每级 `unit` 个单位）。灰阶最深 = 最重要；直接标签优于图例。
/// 揭示：行错开 40 ms、梯级依次点亮；长按选中一行 → `ShTooltip`（钉住 2 s）。
public struct HiRungBars: View {
    let rows: [(label: String, value: Int)]
    let unit: Int
    @StateObject private var pinned = HiPinnedSelection()
    public init(rows: [(label: String, value: Int)], unit: Int) { self.rows = rows; self.unit = max(1, unit) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                HStack(spacing: 12) {
                    Text(r.label).font(.shMono(.xs, .medium)).tracking(0.88).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
                        .frame(width: 56, alignment: .leading)
                    // 梯级只占自己需要的宽度，数字紧跟在最后一级之后（不再被推到最右边）。
                    RungRow(value: r.value, unit: unit, ink: HiChartTokens.ladder(HiChartTokens.fiveStep[min(i, 4)]), index: i, count: rows.count)
                        .frame(maxWidth: CGFloat(max(1, Int((Double(r.value) / Double(unit)).rounded(.up)))) * 10 - 4, maxHeight: 16)
                        .frame(height: 16)
                    Text(HiChartFormat.plain(Double(r.value))).font(.shMono(.xs, .medium)).monospacedDigit().foregroundStyle(Color.sh.foreground)
                        .fixedSize()
                    Spacer(minLength: 0)
                }
                .overlay(alignment: .topTrailing) {
                    if pinned.index == i {
                        ShTooltip("\(r.label) \(HiChartFormat.plain(Double(r.value)))").offset(y: -30).transition(.opacity)
                    }
                }
                .contentShape(.rect)
                .gesture(LongPressGesture(minimumDuration: 0.25).onEnded { _ in pinned.select(i); pinned.select(nil) })
            }
        }
        .animation(.easeOut(duration: 0.05), value: pinned.index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rows.map { "\($0.label) \($0.value)" }.joined(separator: ", "))
    }

    private struct RungRow: View {
        let value: Int, unit: Int
        let ink: Color
        let index: Int, count: Int
        var body: some View {
            HiReveal(duration: HiChartTokens.reveal + HiChartTokens.barStagger * Double(count)) { _, e in
                Canvas { ctx, size in
                    let rungs = max(0, Int((Double(value) / Double(unit)).rounded(.up)))
                    guard rungs > 0 else { return }
                    let pitch = min(10, size.width / CGFloat(rungs))
                    let w = max(2, pitch * 0.6)
                    // 本行的进度：先等行起点（40 ms × 行号），再在 500 ms 内 smooth-out 点亮。
                    let local = HiBezierEase.smoothOut.value(min(1, max(0, (e - HiChartTokens.barStagger * Double(index)) / HiChartTokens.reveal)))
                    let lit = Double(rungs) * local
                    for k in 0..<rungs {
                        let a = min(1, max(0, lit - Double(k)))
                        guard a > 0 else { continue }
                        let r = CGRect(x: CGFloat(k) * pitch, y: 0, width: w, height: size.height)
                        ctx.fill(Path(roundedRect: r, cornerRadius: w / 2), with: .color(ink.opacity(a)))
                    }
                }
            }
        }
    }
}

/// Paired Rungs F7：每行两个系列（墨色 + 第 4 阶灰），例如「完成 / 失败」。
public struct HiPairedRungs: View {
    let rows: [(label: String, a: Int, b: Int)]
    let unit: Int
    public init(rows: [(label: String, a: Int, b: Int)], unit: Int) { self.rows = rows; self.unit = max(1, unit) }
    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                HStack(alignment: .center, spacing: 12) {
                    Text(r.label).font(.shMono(.xs, .medium)).tracking(0.88).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
                        .frame(width: 56, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        line(r.a, HiChartTokens.ladder(0), i)
                        line(r.b, HiChartTokens.ladder(4), i)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rows.map { "\($0.label) \($0.a), \($0.b)" }.joined(separator: "; "))
    }
    private func line(_ v: Int, _ ink: Color, _ i: Int) -> some View {
        HStack(spacing: 8) {
            HiReveal { p, _ in
                Canvas { ctx, size in
                    let rungs = Int((Double(v) / Double(unit)).rounded(.up))
                    guard rungs > 0 else { return }
                    let pitch = min(10, size.width / CGFloat(rungs)); let w = max(2, pitch * 0.6)
                    let lit = Double(rungs) * p
                    for k in 0..<rungs {
                        let a = min(1, max(0, lit - Double(k))); guard a > 0 else { continue }
                        ctx.fill(Path(roundedRect: CGRect(x: CGFloat(k) * pitch, y: 0, width: w, height: size.height), cornerRadius: w / 2), with: .color(ink.opacity(a)))
                    }
                }
            }
            .frame(height: 10)
            Text(HiChartFormat.plain(Double(v))).font(.shMono(.xs, .medium)).monospacedDigit().foregroundStyle(Color.sh.foreground).frame(minWidth: 24, alignment: .trailing)
        }
    }
}
