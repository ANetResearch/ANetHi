import Foundation
import HiCore
import Observation
import UIKit

/// UX v3 §11.3：词表缓存。App 启动与每新增 20 条记忆后异步重算；开录时同步读现成结果（热路径不计算）。
/// 词表只喂本机 `AnalysisContext`，永不外发（SmartFix 只发与可疑片段相近的 <= 20 项，见 `SmartFix`）。
@MainActor @Observable
final class LexiconStore {
    static let shared = LexiconStore()
    private(set) var terms: [String] = []
    @ObservationIgnored private var sinceRefresh = 0
    @ObservationIgnored private var refreshing = false
    /// 用户固定的词（设置里还没有 UI；先读 UserDefaults，WP3 之后可接）。
    var pinned: [String] { UserDefaults.standard.stringArray(forKey: "speech.pinnedTerms") ?? [] }

    /// 看一条新记忆：每 20 条重算一次。
    func noteCaptured(vault: Vault) {
        sinceRefresh += 1
        if sinceRefresh >= 20 { Task { await refresh(vault: vault) } }
    }

    func refresh(vault: Vault) async {
        guard !refreshing else { return }
        refreshing = true
        sinceRefresh = 0
        defer { refreshing = false }
        let pinned = pinned
        let out: [String] = await Task.detached(priority: .utility) {
            let items = (try? vault.recent(limit: 500)) ?? []
            let docs = items.map { m in
                Lexicon.Doc(text: [m.title, m.contentText, m.userText].compactMap { $0 }.joined(separator: "\n"), date: m.capturedAt)
            }
            return Lexicon.terms(from: docs, pinned: pinned, limit: 100)
        }.value
        terms = out
    }

    #if DEBUG
    /// 调试 / 测试：直接指定词表。
    func setForTesting(_ t: [String]) { terms = t }
    #endif
}

/// 平台词典：`UITextChecker`（iOS）。纠错与 SmartFix 的「是不是词」判断。
enum SpeechDictionary {
    @MainActor static let checker = UITextChecker()
    @MainActor static func isWord(_ w: String) -> Bool {
        let ns = w as NSString
        let r = checker.rangeOfMisspelledWord(in: w, range: NSRange(location: 0, length: ns.length), startingAt: 0, wrap: false, language: "en_US")
        return r.location == NSNotFound
    }
}
