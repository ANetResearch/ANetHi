import Foundation
import Testing
@testable import HiTokenizer

/// 与 HuggingFace tokenizers 金样本逐 token 比对。资源目录由环境变量 HI_TOKEXPORT 指定
/// （scripts/privacy/export_tokenizer.py 的输出：xlmr-tok.bin + golden.json）。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HI_TOKEXPORT"] != nil))
struct TokenizerGoldenTests {
    struct Gold: Decodable { var text: String; var ids: [Int32]; var offsets: [[Int]]; var tokens: [String] }

    @Test func matchesHuggingFace() throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HI_TOKEXPORT"]!)
        let t0 = Date()
        let tok = try XLMRTokenizer(contentsOf: dir.appendingPathComponent("xlmr-tok.bin"))
        print("load ms", Int(Date().timeIntervalSince(t0) * 1000))
        let gold = try JSONDecoder().decode([Gold].self, from: Data(contentsOf: dir.appendingPathComponent("golden.json")))
        var idMismatch = 0, offMismatch = 0
        for g in gold {
            var e = tok.encode(g.text)
            // HF tokenizer.json 带 truncation(max_length=512)：金样本被截成 511 + </s>。我们不截断（窗口另做），对齐比较。
            if g.ids.count == 512, e.ids.count > 512 {
                e.ids = Array(e.ids.prefix(511)) + [tok.eosID]
                e.offsets = Array(e.offsets.prefix(511)) + [0..<0]
            }
            let offs = e.offsets.map { [$0.lowerBound, $0.upperBound] }
            if e.ids != g.ids {
                idMismatch += 1
                let k = (0..<min(e.ids.count, g.ids.count)).first { e.ids[$0] != g.ids[$0] } ?? min(e.ids.count, g.ids.count)
                let lo = max(0, k - 2)
                let o = k < g.offsets.count ? g.offsets[k] : [0, 0]
                let u = Array(g.text.utf16)
                let ctx = String(decoding: u[max(0, o[0] - 12)..<min(u.count, o[1] + 12)], as: UTF16.self)
                print("IDS@\(k) got \(e.ids[lo..<min(e.ids.count, k + 4)]) want \(g.ids[lo..<min(g.ids.count, k + 4)]) toks \(g.tokens[lo..<min(g.tokens.count, k + 4)]) ctx \(ctx.debugDescription)")
            } else if offs != g.offsets {
                offMismatch += 1
                print("OFFS \(g.text.debugDescription)\n  got  \(offs)\n  want \(g.offsets)")
            }
        }
        print("golden \(gold.count) idMismatch=\(idMismatch) offMismatch=\(offMismatch)")
        #expect(idMismatch == 0)
    }
}
