import HiCore
import SwiftUI

/// 一段话轮文字：Hi / 你的话轮、hero、Ask 回答共用。
/// - 单个 `Text`；`reveal` 时挂 `WordRevealRenderer`（M1：单词显现，总时长 <= 900 ms，流式文字只显现新到的词）。
/// - `[n]` 引用渲染成 `cite` 角色（13 pt Medium、下划线），是 `anethi-cite://n` 链接，点按回调 `onCite(n)`。
/// - 减弱动效：整段 150 ms 淡入，没有位移 / 模糊。
public struct HiTurnText: View {
    let text: String
    let role: ConversationRole
    let ink: CGFloat?
    let reveal: Bool
    let skip: Int
    let onRevealDone: (() -> Void)?
    let onCite: ((Int) -> Void)?

    @Environment(\.conversationReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.legibilityWeight) private var legibility
    @State private var base = 0
    @State private var progress: Double
    @State private var shownText: String
    @State private var span = 0.25
    @State private var fade: Double
    @State private var animating = false
    @State private var token = 0

    public init(_ text: String, role: ConversationRole, ink: CGFloat? = nil, reveal: Bool = false, skip: Int = 0,
                onRevealDone: (() -> Void)? = nil, onCite: ((Int) -> Void)? = nil) {
        self.text = text; self.role = role; self.ink = ink; self.reveal = reveal; self.skip = skip
        self.onRevealDone = onRevealDone; self.onCite = onCite
        _progress = State(initialValue: reveal ? 0 : 1)
        _shownText = State(initialValue: reveal ? "" : text)
        _fade = State(initialValue: reveal ? 0 : 1)
    }

    public var body: some View {
        let tokens = Self.merged(text)
        let built = buildText(tokens)
        Group {
            if reveal, !reduce {
                built.textRenderer(WordRevealRenderer(progress: progress, firstWord: base, wordCount: tokens.count, wordSpan: span,
                                                      blur: tokens.count <= 40 ? ConversationMotion_blur : 0))
            } else if reveal {
                built.opacity(fade)
            } else {
                built
            }
        }
        .conversationText(role, ink: ink)
        .tint(Color.sh.foreground)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "anethi-cite", let n = url.host.flatMap(Int.init) { onCite?(n); return .handled }
            return .systemAction
        })
        .onAppear { if reveal { start(from: 0, of: tokens.count) } }
        .onChange(of: text) { old, new in
            guard reveal else { return }
            if new.hasPrefix(old), !old.isEmpty { start(from: Self.merged(old).count, of: Self.merged(new).count) }
            else { start(from: 0, of: Self.merged(new).count) }
        }
        .onChange(of: skip) { _, _ in finish() }
    }

    private let ConversationMotion_blur: CGFloat = 3

    // MARK: 构造

    /// 分词后把被拆开的 `[n]` 引用并回同一个词（`week[` + `1], ` -> `week[1], `），这样引用才能被识别并上样式。
    static func merged(_ text: String) -> [String] {
        var out: [String] = []
        var carry = ""
        for tok in WordSplitter.tokens(text) {
            let cur = carry + tok
            let open = cur.lastIndex(of: "[")
            if let open, !cur[open...].contains("]"), cur.distance(from: open, to: cur.endIndex) <= 6 { carry = cur; continue }
            carry = ""
            out.append(cur)
        }
        if !carry.isEmpty { out.append(carry) }
        return out
    }

    private func buildText(_ tokens: [String]) -> Text {
        let hasCite = text.contains("[")
        if !hasCite && !(reveal && !reduce) { return Text(verbatim: text) }
        var out = Text(verbatim: "")
        for (i, tok) in tokens.enumerated() {
            let piece = pieces(tok, hasCite: hasCite)
            out = out + (reveal && !reduce ? piece.customAttribute(WordIndex(index: i)) : piece)
        }
        return out
    }

    private func pieces(_ token: String, hasCite: Bool) -> Text {
        guard hasCite else { return Text(verbatim: token) }
        var t = Text(verbatim: "")
        var rest = Substring(token)
        while let open = rest.firstIndex(of: "["), let close = rest[open...].firstIndex(of: "]"),
              let n = Int(rest[rest.index(after: open)..<close]) {
            if open > rest.startIndex { t = t + Text(verbatim: String(rest[rest.startIndex..<open])) }
            t = t + cite(n, spaced: open > rest.startIndex)
            rest = rest[rest.index(after: close)...]
        }
        if !rest.isEmpty { t = t + Text(verbatim: String(rest)) }
        return t
    }

    private func cite(_ n: Int, spaced: Bool = false) -> Text {
        let lang = LanguageModel.shared.current
        let f = ConversationTypography.uiFont(.cite, language: lang, category: dts, bold: legibility == .bold)
        let mark = Text(verbatim: "[\(n)]").font(Font(f as CTFont)).underline(true, color: Color.sh.foreground.opacity(0.35))
        return spaced ? Text(verbatim: "\u{2009}") + mark : mark
    }

    // MARK: 动画

    private func start(from first: Int, of total: Int) {
        token += 1
        let mine = token
        let fresh = max(1, total - first)
        if reduce {
            fade = 0
            withAnimation(.linear(duration: ConversationMotion.reduceDuration)) { fade = 1 }
            return
        }
        base = first
        let stagger = ConversationMotion.stagger(wordCount: fresh)
        let totalTime = ConversationMotion.wordDuration + stagger * Double(max(0, fresh - 1))
        span = min(1, ConversationMotion.wordDuration / max(0.01, totalTime))
        progress = 0
        animating = true
        withAnimation(.linear(duration: totalTime)) { progress = 1 }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(totalTime + 0.05))
            guard mine == token else { return }
            animating = false
            onRevealDone?()
        }
    }

    private func finish() {
        token += 1
        withAnimation(nil) { progress = 1; fade = 1 }
        animating = false
        onRevealDone?()
    }
}
