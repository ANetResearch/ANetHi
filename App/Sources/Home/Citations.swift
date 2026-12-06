import Foundation
import HiCore
import HiDesign
import SwiftUI
import UIKit

/// 一个来源的展示数据（规格 6.1：只用今天真有的数据——没有相关度分数、没有逐句映射）。
struct CitationInfo: Identifiable, Equatable {
    var id: String
    var title: String
    var icon: LucideIcon
    var kindLabel: String
    var at: Date?
    var deleted: Bool
    var excerpt: String
    var matched: String?
    var sourceApp: String?
    var thumbnail: UIImage?
    /// 引用该来源的那一句（来源抽屉的引文 = 被引原文）。
    var fullText: String

    static func == (a: CitationInfo, b: CitationInfo) -> Bool {
        a.id == b.id && a.title == b.title && a.excerpt == b.excerpt && a.deleted == b.deleted && a.at == b.at
    }

    static func icon(for kind: MemoryItem.Kind?) -> LucideIcon {
        switch kind {
        case .voice: .mic
        case .screenshot: .image
        case .photo: .camera
        case .link: .link
        case .screenNarration: .screenShare
        case .agentResult: .bot
        case .text, .file, .none: .fileText
        }
    }

    static func kindLabel(for kind: MemoryItem.Kind?) -> String {
        switch kind {
        case .voice: V4.home("kind.voice")
        case .screenshot: V4.home("kind.screenshot")
        case .photo: V4.home("kind.photo")
        case .link: V4.home("kind.link")
        case .screenNarration: V4.home("kind.tell")
        case .agentResult: V4.home("kind.result")
        case .file: V4.home("kind.file")
        case .text, .none: V4.home("kind.note")
        }
    }

    /// 读 Vault：`query` 是答案里引用它的那一句（挑最贴的原文句）。
    @MainActor static func make(_ c: CitationModel, query: String, session: NoteSession) -> CitationInfo {
        let item = c.deleted ? nil : ((try? session.store.vault.get(id: c.id)) ?? nil)
        let text = item.flatMap { [$0.userText, $0.contentText, $0.title].compactMap { $0 }.first { !$0.isEmpty } } ?? c.title
        let pick = ExcerptPicker.best(for: query, in: text)
        var thumb: UIImage?
        if let a = item?.assets.first(where: { $0.mime.hasPrefix("image") }) {
            thumb = UIImage(contentsOfFile: session.store.vault.filesDirectory.appendingPathComponent(a.path).path)
        }
        let kind = c.kind ?? item?.kind
        return CitationInfo(id: c.id, title: c.title.isEmpty ? (item?.title ?? kindLabel(for: kind)) : c.title, icon: icon(for: kind), kindLabel: kindLabel(for: kind),
                            at: c.at ?? item?.capturedAt, deleted: c.deleted, excerpt: pick.excerpt, matched: pick.matched,
                            sourceApp: item?.sourceApp, thumbnail: thumb, fullText: text)
    }

    /// `Dec 2` / `12月2日`
    var shortDate: String {
        guard let at else { return "" }
        return at.formatted(.dateTime.day().month(.abbreviated).locale(.hi))
    }
    var longDate: String {
        guard let at else { return "" }
        return at.formatted(.dateTime.day().month(.wide).locale(.hi))
    }
    func a11yLabel(_ n: Int) -> String { V4.home("cite.a11y", n, title, longDate) }
}

/// 一次答案的全部来源 + 解析后的标记（视图的单一输入）。
struct AnswerSources {
    var markup: AnswerMarkup
    /// 与 `markup.sources` 对齐：`items[display - 1]`。
    var items: [CitationInfo]
    /// 全部来源（含没有被标记引用到的），按 `CitationModel` 顺序。
    var all: [CitationInfo]

    @MainActor static func make(snapshot s: AskSnapshot, text: String, session: NoteSession) -> AnswerSources {
        let markup = AnswerBody.markup(text, citationCount: s.citations.count, streaming: false).0
        var cache: [Int: CitationInfo] = [:]
        func info(_ i: Int, query: String) -> CitationInfo {
            if let c = cache[i] { return c }
            let c = CitationInfo.make(s.citations[i], query: query, session: session)
            cache[i] = c; return c
        }
        // 每个来源用「引用它的那一句」作 query
        let sentences = Self.sentences(for: markup)
        var items: [CitationInfo] = []
        for (d, src) in markup.sources.enumerated() {
            guard src < s.citations.count else { continue }
            let q = sentences[d + 1].flatMap { $0.isEmpty ? nil : $0 } ?? markup.plain
            items.append(info(src, query: q))
        }
        let all = s.citations.indices.map { info($0, query: markup.plain) }
        return AnswerSources(markup: markup, items: items, all: all)
    }

    /// display 编号 -> 引用它的第一句。
    static func sentences(for m: AnswerMarkup) -> [Int: String] {
        var out: [Int: String] = [:]
        var cur = ""
        for t in m.tokens {
            switch t {
            case .word(let w, let sp), .char(let w, let sp): cur += (sp && !cur.isEmpty ? " " : "") + w
            case .glue(let g):
                cur += g
            case .marker(let d, _): if out[d] == nil { out[d] = cur.trimmingCharacters(in: .whitespaces) }
            case .paragraph: cur = ""
            }
            if case .glue(let g) = t, "。！？.!?".contains(g) { cur = "" }
            if case .word(let w, _) = t, let l = w.last, ".!?".contains(l) { cur = "" }
        }
        return out
    }
}
