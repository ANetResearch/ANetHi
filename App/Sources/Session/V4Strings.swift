import Foundation
import HiCore
import SwiftUI

/// UX v4 文案表（`App/Resources/V4Home|V4Menu|V4Pages|V4Node.xcstrings`，key 见规格 11.4）。WP0 拥有；表内容由各 WP 编辑（H = WP2，M/P = WP3）。
/// 经 `Bundle.main.hi` 自管 lproj 查表：随 App 内语言实时切换，与系统语言无关。缺 key 时返回 key 本身。
/// 计数类参数是 `%lld`（传 `Int`），文字参数是 `%@`；两个及以上参数时是位置说明符（`%1$lld` `%2$@`）。
///
/// 用法：`V4.home("first.hi")` · `V4.home("trace.kept.note", t)` · `V4.render(sentence)` · `V4.render(greeting)`。
/// 视图在 `body` 里调用即可：`LanguageModel.shared.current` 被读取，语言切换时会重绘。
nonisolated enum V4Table: String, Sendable {
    case home = "V4Home", menu = "V4Menu", pages = "V4Pages", node = "V4Node"
    /// Note documents: Peek and the full-screen viewer (doc ux-v4/34).
    case docs = "V4Docs"
    /// The tab navigation (ia-spec 6.11, 6.13) and the task screens, requests and tasks (ia-spec 6.1, 6.12).
    case shell = "Shell", tasks = "Tasks"
}

nonisolated enum V4 {
    static func text(_ key: String, _ table: V4Table) -> String {
        Bundle.main.hi.localizedString(forKey: key, value: nil, table: table.rawValue)
    }

    static func format(_ key: String, _ table: V4Table, _ args: CVarArg...) -> String {
        String(format: text(key, table), locale: .hi, arguments: args)
    }

    static func format(_ key: String, _ table: V4Table, arguments: [CVarArg]) -> String {
        String(format: text(key, table), locale: .hi, arguments: arguments)
    }

    // 便捷入口
    static func home(_ key: String) -> String { text(key, .home) }
    static func menu(_ key: String) -> String { text(key, .menu) }
    static func pages(_ key: String) -> String { text(key, .pages) }
    static func node(_ key: String) -> String { text(key, .node) }
    static func docs(_ key: String) -> String { text(key, .docs) }
    static func shell(_ key: String) -> String { text(key, .shell) }
    static func tasks(_ key: String) -> String { text(key, .tasks) }
    static func home(_ key: String, _ args: CVarArg...) -> String { format(key, .home, arguments: args) }
    static func menu(_ key: String, _ args: CVarArg...) -> String { format(key, .menu, arguments: args) }
    static func pages(_ key: String, _ args: CVarArg...) -> String { format(key, .pages, arguments: args) }
    static func node(_ key: String, _ args: CVarArg...) -> String { format(key, .node, arguments: args) }
    static func docs(_ key: String, _ args: CVarArg...) -> String { format(key, .docs, arguments: args) }
    static func shell(_ key: String, _ args: CVarArg...) -> String { format(key, .shell, arguments: args) }
    static func tasks(_ key: String, _ args: CVarArg...) -> String { format(key, .tasks, arguments: args) }

    /// 一句 `V4Sentence`（key + 参数 / 原文）→ 当前语言的字符串。
    static func render(_ s: V4Sentence) -> String {
        if let v = s.verbatim { return v }
        guard let key = s.key else { return "" }
        let table: V4Table = switch s.table { case .home: .home; case .menu: .menu; case .pages: .pages }
        if s.args.isEmpty { return text(key, table) }
        let cv: [CVarArg] = s.args.map { a in switch a { case .int(let n): n; case .text(let t): t } }
        return format(key, table, arguments: cv)
    }

    /// 问候（`GreetingPolicy.Greeting`）：`hero.*` 随规格 11.4 搬进了 V4Home 表。
    static func render(_ g: GreetingPolicy.Greeting) -> String {
        let args: [CVarArg] = g.args.map { (a) -> CVarArg in
            switch a { case .int(let n): return n; case .text(let s): return s }
        }
        return args.isEmpty ? home(g.key) : format(g.key, .home, arguments: args)
    }
}
