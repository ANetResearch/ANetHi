import HiCore
import HiDesign
import SwiftUI
import UIKit

// MARK: - Layout

nonisolated enum FlowItemKind { case word(space: Bool), char(space: Bool), glue, marker }

nonisolated struct FlowKindKey: LayoutValueKey { static let defaultValue: FlowItemKind = .word(space: true) }

/// 把「词视图 + 角标视图」排成行（规格 6.2）：最后一个词与它后面的角标是一个不可断单元；CJK 逐字、可在任意字前断行；
/// 收尾标点贴住前一个字。角标只占 16 pt 版面（命中区由视图自己用 `contentShape` 撑到 44），所以不会撑高行。
struct HiFlowLayout: Layout {
    var spaceWidth: CGFloat
    var lineHeight: CGFloat
    /// 行顶到基线的距离。
    var baseline: CGFloat
    var markerSize: CGFloat = HomeMetrics.markerSize
    /// 角标底边高于基线的量（规格：baseline raised 6）。
    var markerRaise: CGFloat = 6
    var markerGap: CGFloat = 3

    struct Plan { var frames: [CGRect]; var size: CGSize; var width: CGFloat = 0 }

    private struct Unit { var indices: [Int]; var spaceBefore: CGFloat; var width: CGFloat }

    func plan(width maxWidth: CGFloat, subviews: Subviews) -> Plan {
        var units: [Unit] = []
        var sizes: [CGSize] = []
        for (i, s) in subviews.enumerated() {
            let sz = s.sizeThatFits(.unspecified)
            sizes.append(sz)
            switch s[FlowKindKey.self] {
            case .glue:
                if units.isEmpty { units.append(Unit(indices: [i], spaceBefore: 0, width: sz.width)) }
                else { units[units.count - 1].indices.append(i); units[units.count - 1].width += sz.width }
            case .marker:
                if units.isEmpty { units.append(Unit(indices: [i], spaceBefore: 0, width: sz.width)) }
                else { units[units.count - 1].indices.append(i); units[units.count - 1].width += markerGap + sz.width }
            case .word(let space), .char(let space):
                units.append(Unit(indices: [i], spaceBefore: space && !units.isEmpty ? spaceWidth : 0, width: sz.width))
            }
        }
        var frames = [CGRect](repeating: .zero, count: subviews.count)
        // 先分行，再摆放：最后一行只剩一个单元（孤字）时，把上一行的末单元挪下来（禁孤字 / widow control）。
        var lines: [[Int]] = []         // 每行的 unit 序号
        var cur: [Int] = []
        var x: CGFloat = 0, widest: CGFloat = 0
        for (ui, u) in units.enumerated() {
            let need = (x == 0 ? 0 : u.spaceBefore) + u.width
            if x > 0, x + need > maxWidth { lines.append(cur); cur = []; x = 0 }
            x += (x == 0 ? 0 : u.spaceBefore) + u.width
            cur.append(ui)
        }
        if !cur.isEmpty { lines.append(cur) }
        if lines.count > 1, lines[lines.count - 1].count == 1, lines[lines.count - 2].count >= 3 {
            let moved = lines[lines.count - 2].removeLast()
            lines[lines.count - 1].insert(moved, at: 0)
        }
        x = 0
        for (line, members) in lines.enumerated() {
            x = 0
            for (n, ui) in members.enumerated() {
                let u = units[ui]
                if n > 0 { x += u.spaceBefore }
                let top = CGFloat(line) * lineHeight
                for (k, i) in u.indices.enumerated() {
                    let sz = sizes[i]
                    if case .marker = subviews[i][FlowKindKey.self] {
                        let y = top + baseline - markerRaise - sz.height
                        frames[i] = CGRect(x: x + (k > 0 ? markerGap : 0), y: y, width: sz.width, height: sz.height)
                        x += markerGap + sz.width
                    } else {
                        frames[i] = CGRect(x: x, y: top + (lineHeight - sz.height) / 2, width: sz.width, height: sz.height)
                        x += sz.width
                    }
                }
            }
            widest = max(widest, x)
        }
        let line = max(0, lines.count - 1)
        let rows = units.isEmpty ? 0 : line + 1
        return Plan(frames: frames, size: CGSize(width: min(maxWidth, widest), height: CGFloat(rows) * lineHeight), width: maxWidth)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan?) -> CGSize {
        let w = proposal.width ?? 10_000
        let p: Plan
        if let c = cache, c.width == w, c.frames.count == subviews.count { p = c } else { p = plan(width: w, subviews: subviews); cache = p }
        return CGSize(width: proposal.width ?? p.size.width, height: p.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan?) {
        // 复用 sizeThatFits 刚算好的版面（同宽即同结果；子视图一变系统就清缓存）。
        let p: Plan
        if let c = cache, c.width == bounds.width, c.frames.count == subviews.count { p = c }
        else { p = plan(width: bounds.width, subviews: subviews); cache = p }
        for (i, s) in subviews.enumerated() {
            let f = p.frames[i]
            s.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), anchor: .topLeading, proposal: ProposedViewSize(f.size))
        }
    }

    func makeCache(subviews: Subviews) -> Plan? { nil }
}

// MARK: - View

/// Ask 答案的正文：逐词视图 + 引用角标的流式排版（规格 6.2）。
/// - 过 400 词的完成答案退回「每段一个 `Text`，角标挂在段尾」（规格记载的降级路径）。
/// - 整段对 VoiceOver 是一个元素；来源经 `accessibilityActions` 暴露（"Source 1: …"）。
struct HiFlowText: View {
    let markup: AnswerMarkup
    let size: StageRole
    /// 当前打开预览的角标（出现序号）。
    var selected: Int?
    /// 角标的朗读标签：显示编号 -> "Source 1: Contract email, 2 December"。
    var markerLabel: (Int) -> String = { "\($0)" }
    var onMarker: (_ occurrence: Int, _ display: Int) -> Void = { _, _ in }
    var animatesArrival = false

    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var dts

    private static let wordLimit = 400

    /// The Stage holds at AX1 (`.dynamicTypeSize` below), so the measured fonts do too.
    private var typeSize: DynamicTypeSize { min(dts, .accessibility1) }
    private var role: HiType { HiType(size) }
    private var script: HiScript { HiScript.of(markup.plain) }
    private var font: Font { HiFont.font(role, size: typeSize, script: script) }
    private var ui: UIFont { HiFont.ui(role, size: typeSize, script: script) }
    private var tracking: CGFloat { HiFont.tracking(role, script: script, size: typeSize) }
    /// The role's line box for the answer's script (doc 35: PingFang's box for CJK), scaled with the text size.
    private var lineBox: CGFloat { HiFont.lineBox(role, script: script, size: typeSize) }
    private var spaceWidth: CGFloat { (" " as NSString).size(withAttributes: [.font: ui]).width }
    private var baseline: CGFloat { (lineBox - ui.lineHeight) / 2 + ui.ascender }

    struct Item: Identifiable { let id: Int; let token: AnswerToken; let occurrence: Int? }

    /// 段落切分 + 每个角标的全局出现序号。
    private var paragraphs: [[Item]] {
        var out: [[Item]] = [[]]
        var occ = 0
        for (i, t) in markup.tokens.enumerated() {
            if t == .paragraph { out.append([]); continue }
            if case .marker = t { out[out.count - 1].append(Item(id: i, token: t, occurrence: occ)); occ += 1 }
            else { out[out.count - 1].append(Item(id: i, token: t, occurrence: nil)) }
        }
        return out
    }

    private var wordCount: Int { markup.tokens.filter { t in switch t { case .marker, .paragraph: false; default: true } }.count }

    var body: some View {
        let paras = paragraphs
        let long = wordCount > Self.wordLimit      // 每次 body 只算一次
        VStack(alignment: .leading, spacing: HiFont.paragraphGap(role, script: script, size: typeSize)) {
            ForEach(Array(paras.enumerated()), id: \.offset) { _, para in
                if long { fallback(para) } else { flow(para) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(markup.plain)
        .accessibilityActions {
            ForEach(Array(markup.sources.enumerated()), id: \.offset) { i, _ in
                Button(markerLabel(i + 1)) { onMarker(firstOccurrence(of: i + 1), i + 1) }
            }
        }
    }

    private func firstOccurrence(of display: Int) -> Int {
        var occ = 0
        for t in markup.tokens { if case .marker(let d, _) = t { if d == display { return occ }; occ += 1 } }
        return 0
    }

    private func flow(_ para: [Item]) -> some View {
        HiFlowLayout(spaceWidth: spaceWidth, lineHeight: lineBox, baseline: baseline) {
            ForEach(para) { item in
                tokenView(item.token, occurrence: item.occurrence, span: markup.spans[item.id])
                    .layoutValue(key: FlowKindKey.self, value: kind(item.token))
                    .transition(reduce || !animatesArrival ? .identity : .opacity)
            }
        }
        .animation(reduce || !animatesArrival ? nil : Motion.td.smoothOut(Motion.td.verySlow), value: para.count)
    }

    /// 超长答案：每段一个 `Text`，角标排在段尾。
    private func fallback(_ para: [Item]) -> some View {
        let body = AnswerMarkup.render(para.map(\.token))
        let markers: [(Int, Int)] = para.compactMap { i in if case .marker(let d, _) = i.token, let o = i.occurrence { return (o, d) } else { return nil } }
        return VStack(alignment: .leading, spacing: 6) {
            HiText(body, role).stageBlock()
            if !markers.isEmpty {
                HStack(spacing: 3) { ForEach(markers, id: \.0) { o, d in markerView(display: d, occurrence: o) } }
            }
        }
    }

    private func kind(_ t: AnswerToken) -> FlowItemKind {
        switch t {
        case .word(_, let s): .word(space: s)
        case .char(_, let s): .char(space: s)
        case .glue: .glue
        case .marker: .marker
        case .paragraph: .glue
        }
    }

    @ViewBuilder private func tokenView(_ t: AnswerToken, occurrence: Int?, span: AnswerSpan? = nil) -> some View {
        switch t {
        case .word(let s, _), .char(let s, _), .glue(let s):
            Text(s).font(span.map { StageSpanStyle.font($0, role, size: typeSize, script: script) } ?? font).tracking(tracking).foregroundStyle(Color.sh.foreground)   // lint-type:allow word layout: role font and tracking from HiFont, measured with the same UIFont
                .strikethrough(span?.strike == true).fixedSize().modifier(StageSpanStyle(span: span))
        case .marker(let d, _):
            markerView(display: d, occurrence: occurrence ?? 0)
        case .paragraph:
            EmptyView()
        }
    }

    private func markerView(display: Int, occurrence: Int) -> some View {
        Button { onMarker(occurrence, display) } label: {
            ShBadge("\(display)", variant: .outline, size: .marker)
                .shHoverAnchor(id: HiFlowText.anchorID(occurrence))
                .opacity(selected == occurrence ? 0.55 : 1)
                .contentShape(Rectangle().inset(by: -(HomeMetrics.markerHit - HomeMetrics.markerSize) / 2))
        }
        .buttonStyle(MarkerPressStyle())
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.25).onEnded { _ in onMarker(occurrence, display) })
        .accessibilityHidden(true)
    }

    static func anchorID(_ occurrence: Int) -> String { "marker-\(occurrence)" }
}

private struct MarkerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

extension AnswerMarkup {
    /// 把 token 还原成一段文字（降级路径：不含角标）。
    static func render(_ tokens: [AnswerToken]) -> String {
        var s = ""
        for t in tokens {
            switch t {
            case .word(let w, let sp), .char(let w, let sp): s += (sp && !s.isEmpty ? " " : "") + w
            case .glue(let g): s += g
            case .marker, .paragraph: break
            }
        }
        return s
    }
}
