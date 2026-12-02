import Foundation
import HiCore
import SwiftUI

/// UX v3 文案表（App/Resources/V3Thread|V3Composer|V3Strip.xcstrings，key 见规格 §12.2）。
/// 经 `Bundle.main.hi` 自管 lproj 查表：随 App 内语言实时切换，与系统语言无关。缺 key 时返回 key 本身。
/// 计数类参数是 `%lld`（传 `Int`）；`appr.high` 的参数用位置说明符（`%1$@ … %2$lld … %3$@`）。
enum V3Table: String, Sendable {
    case thread = "V3Thread"
    case composer = "V3Composer"
    case strip = "V3Strip"
}

nonisolated enum V3 {
    static func text(_ key: String, _ table: V3Table) -> String {
        Bundle.main.hi.localizedString(forKey: key, value: nil, table: table.rawValue)
    }

    static func format(_ key: String, _ table: V3Table, _ args: CVarArg...) -> String {
        String(format: text(key, table), locale: .hi, arguments: args)
    }

    static func format(_ key: String, _ table: V3Table, arguments: [CVarArg]) -> String {
        String(format: text(key, table), locale: .hi, arguments: arguments)
    }

    // 便捷入口
    static func thread(_ key: String) -> String { text(key, .thread) }
    static func composer(_ key: String) -> String { text(key, .composer) }
    static func strip(_ key: String) -> String { text(key, .strip) }

    /// 把问候（`GreetingPolicy.Greeting`）渲染成当前语言的一句话。
    static func render(_ g: GreetingPolicy.Greeting) -> String {
        let args: [CVarArg] = g.args.map { (a) -> CVarArg in
            switch a { case .int(let n): return n; case .text(let s): return s }
        }
        return args.isEmpty ? thread(g.key) : format(g.key, .thread, arguments: args)
    }
}
