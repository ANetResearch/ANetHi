import Foundation
import SwiftUI

/// M1 单词显现的标记：每个词一个 `TextAttribute`，让整段文字仍是**一个 `Text`**，由 `WordRevealRenderer` 按词绘制。
/// 规格硬规则：不允许「一词一视图」。
struct WordIndex: TextAttribute {
    var index: Int
}

/// 单词显现渲染器（M1）：每个词 opacity 0→1、向上 4 pt、<= 40 词时附带 3 pt 模糊。
/// `progress`（0…1）是 `Animatable`：外部用 `withAnimation(.linear(duration: total))` 驱动；词的先后与缓动在这里算。
/// 从 `firstWord` 起的词参与动画，更早的词已全部可见（流式回答每来一块只显现新词）。
public struct WordRevealRenderer: TextRenderer, Animatable {
    public var progress: Double
    public var firstWord: Int
    public var wordCount: Int
    /// 每个词动画占总时长的比例（0…1）。
    public var wordSpan: Double
    public var travel: CGFloat
    public var blur: CGFloat

    public init(progress: Double, firstWord: Int, wordCount: Int, wordSpan: Double, travel: CGFloat = 4, blur: CGFloat = 0) {
        self.progress = progress; self.firstWord = firstWord; self.wordCount = wordCount
        self.wordSpan = wordSpan; self.travel = travel; self.blur = blur
    }

    public var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    public func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        let fresh = max(1, wordCount - firstWord)
        for line in layout {
            for run in line {
                let idx = run[WordIndex.self]?.index ?? 0
                guard idx >= firstWord else { ctx.draw(run); continue }
                let j = Double(idx - firstWord)
                let startFraction = fresh > 1 ? j / Double(fresh - 1) * max(0, 1 - wordSpan) : 0
                let raw = wordSpan > 0 ? (progress - startFraction) / wordSpan : 1
                let t = min(1, max(0, raw))
                // smoothOut: 1 - (1 - t)^3
                let e = 1 - pow(1 - t, 3)
                if e <= 0 { continue }
                var c = ctx
                c.opacity = e
                c.translateBy(x: 0, y: (1 - e) * travel)
                if blur > 0, e < 1 { c.addFilter(.blur(radius: (1 - e) * blur)) }
                c.draw(run)
            }
        }
    }
}

/// 分词（en 空白 + zh ICU 分词），每词带其后的标点 / 空白，所以拼回去与原文逐字相同。
enum WordSplitter {
    static func tokens(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var starts: [String.Index] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) { _, r, _, _ in
            starts.append(r.lowerBound)
        }
        if starts.isEmpty { return [text] }
        var out: [String] = []
        for (i, s) in starts.enumerated() {
            let begin = i == 0 ? text.startIndex : s
            let end = i + 1 < starts.count ? starts[i + 1] : text.endIndex
            out.append(String(text[begin..<end]))
        }
        return out
    }

    static func count(_ text: String) -> Int { tokens(text).count }
}
