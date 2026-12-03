import Foundation
import Testing
@testable import HiIntent

// 规格 §4.1：DecisionContext.body 必须与 Fixtures/serialize-golden.jsonl 逐字节一致。
// 这个 fixture 由 GoldenGenerator/gen_serialize_golden.py（独立的 Python 实现）生成，Python 训练端之后也用它自检。

private struct GoldenCase: Decodable {
    let ctx: DecisionContext
    let body: String
}

private func goldenCases() throws -> [GoldenCase] {
    let url = try #require(Bundle.module.url(forResource: "serialize-golden", withExtension: "jsonl", subdirectory: "Fixtures"))
    let data = try Data(contentsOf: url)
    let dec = JSONDecoder()
    return try data.split(separator: 0x0A, omittingEmptySubsequences: true).map { try dec.decode(GoldenCase.self, from: Data($0)) }
}

private func scalarDump(_ s: String) -> String {
    s.unicodeScalars.map { $0.value < 0x80 && $0.value >= 0x20 ? String($0) : "\\u{\(String($0.value, radix: 16))}" }.joined()
}

@Suite struct SerializeGoldenTests {
    @Test func atLeastFortyCases() throws {
        #expect(try goldenCases().count >= 40)
    }

    @Test func bodiesMatchByteForByte() throws {
        let cases = try goldenCases()
        var bad = 0
        for (i, c) in cases.enumerated() {
            let got = c.ctx.body
            // Swift 的 String == 按规范等价比较；这里要的是字节级一致。
            if Array(got.utf8) != Array(c.body.utf8) {
                bad += 1
                Issue.record("golden case \(i + 1) differs\n got: \(scalarDump(got))\nwant: \(scalarDump(c.body))")
            }
        }
        #expect(bad == 0)
    }

    @Test func lengthsAreInUnicodeScalars() {
        // 241 个 😀（每个 1 个标量、2 个 UTF-16 单元、1 个字素簇）：180 + … + 59
        let ctx = DecisionContext(text: String(repeating: "\u{1F600}", count: 241))
        let body = ctx.body
        let msg = String(body.split(separator: "\n", omittingEmptySubsequences: false).last!.dropFirst(4))
        #expect(msg.unicodeScalars.count == 240)
        #expect(msg.unicodeScalars.dropFirst(180).first == "\u{2026}")
    }

    @Test func zwjSequenceIsCutByScalarsNotGraphemes() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        let ocr = String(repeating: "y", count: 159) + family
        let line2 = DecisionContext(att: ["image"], ocr: ocr).body.split(separator: "\n").map(String.init)[1]
        // 159 个 y + 只剩第一个标量 👨
        #expect(line2.hasSuffix("y\u{1F468}\""))
    }

    @Test func nfcAndComposedAreByteIdentical() {
        let a = DecisionContext(text: "cafe\u{301}").body
        let b = DecisionContext(text: "caf\u{E9}").body
        #expect(Array(a.utf8) == Array(b.utf8))
    }

    @Test func noTrailingNewlineAndMsgAlwaysPresent() {
        let b = DecisionContext().body
        #expect(b == "via=typed stage=none last=none agents=none\nmsg=")
        #expect(!b.hasSuffix("\n"))
    }

    @Test func attOrderingMergingAndDropping() {
        #expect(DecisionSerializer.attTokens(["video", "image*2", "image", "bogus", "file*0", "audio*x"]) == ["image*3", "video"])
        #expect(DecisionContext.attachments([(.audio, 1), (.image, 2), (.file, 0)]) == ["image*2", "audio"])
    }

    @Test func sceneIsFilteredDedupedAndCapped() {
        #expect(DecisionSerializer.sceneTokens(["error", "x", "error", "code", "document", "receipt"]) == ["error", "code", "document"])
    }
}
