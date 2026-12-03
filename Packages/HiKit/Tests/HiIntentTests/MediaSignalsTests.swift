import Foundation
import Testing
@testable import HiIntent

@Suite struct MediaSignalsTests {
    @Test func labelsMapToTheSceneVocabulary() {
        #expect(SceneMapper.scene(forLabel: "document") == .document)
        #expect(SceneMapper.scene(forLabel: "Receipt") == .receipt)
        #expect(SceneMapper.scene(forLabel: "adult") == .person)
        #expect(SceneMapper.scene(forLabel: "fruit") == .food)
        #expect(SceneMapper.scene(forLabel: "mountain") == .place)
        #expect(SceneMapper.scene(forLabel: "bottle") == .product)
        #expect(SceneMapper.scene(forLabel: "ufo") == nil)
        let s = SceneMapper.scenes(fromLabels: [("fruit", 0.9), ("adult", 0.6), ("meal", 0.5), ("outdoor", 0.1), ("document", 0.3)])
        #expect(s == [.food, .person, .document])       // 置信度排序、去重、过滤 < 0.25
    }

    @Test func errorHeuristicAcceptsEnglishAndChinese() {
        #expect(SceneMapper.looksLikeError("Unhandled Exception: null pointer"))
        #expect(SceneMapper.looksLikeError("Build failed with 3 errors"))
        #expect(SceneMapper.looksLikeError("请求失败，请稍后再试"))
        #expect(SceneMapper.looksLikeError("系统异常"))
        #expect(!SceneMapper.looksLikeError("Lunch at noon"))
    }

    @Test func codeHeuristicNeedsThreeLines() {
        let code = ["func add(a: Int, b: Int) -> Int {", "  let c = a + b;", "  return c", "}"]
        #expect(SceneMapper.looksLikeCode(code))
        #expect(!SceneMapper.looksLikeCode(Array(code.prefix(2))))
        #expect(!SceneMapper.looksLikeCode(["Dear Anna,", "thanks for the note.", "see you soon"]))
    }

    @Test func chatHeuristicNeedsShortTimedOrNamedLines() {
        #expect(SceneMapper.looksLikeChat(["Anna", "10:32", "are we still on for lunch", "Me", "10:33", "yes noon"]))
        #expect(SceneMapper.looksLikeChat(["小林：周五能交吗", "我：可以", "小林：好的", "我：发你"]))
        #expect(!SceneMapper.looksLikeChat(["one", "two"]))
        #expect(!SceneMapper.looksLikeChat(["a paragraph of ordinary prose that goes on and on and on for far longer than a chat bubble would", "another long line of ordinary prose that is not a chat bubble either, really", "third"]))
    }

    @Test func receiptHeuristicNeedsTotalsAndPrices() {
        let t = "Coffee 3.50\nBagel 4.25\nTotal 7.75"
        #expect(SceneMapper.looksLikeReceipt(MediaOCR.lines(t), t))
        let n = "Total recall\nwas a film"
        #expect(!SceneMapper.looksLikeReceipt(MediaOCR.lines(n), n))
    }

    @Test func heuristicsComeFirstAndSceneListIsCapped() {
        let ocr = "Traceback (most recent call last):\n  File \"a.py\", line 3, in <module>\n    x = foo(1);\n    y = bar[2];\nValueError: bad"
        let s = SceneMapper.scenes(labels: [("document", 0.9), ("adult", 0.8), ("fruit", 0.7)], ocr: ocr)
        #expect(s.first == .error)
        #expect(s.contains(.code))
        #expect(s.count <= 3)
        #expect(SceneMapper.scenes(labels: [], ocr: "").isEmpty)
    }

    @Test func manyPlainLinesLookLikeADocument() {
        let ocr = (1...8).map { "paragraph line number \($0) of the page" }.joined(separator: "\n")
        #expect(SceneMapper.heuristics(ocr: ocr) == [.document])
    }

    @Test func ocrJoinCollapsesWhitespaceAndDedupesLines() {
        #expect(MediaOCR.cleanLine("  a \t b\u{00A0}\u{3000}c ") == "a b c")
        #expect(MediaOCR.join(["Hello  world\nfoo", "foo\nHELLO world\nbar"]) == "Hello world\nfoo\nbar")
        #expect(MediaOCR.join(["", "  "]).isEmpty)
    }

    @Test func nearDuplicateKeyframesAreDroppedByOCRText() {
        let a = "Slide 1\nWelcome\nAgenda"
        let b = "Slide 1\nWelcome\nAgenda"          // 同一帧
        let c = "Slide 2\nBudget\nQ3 numbers"
        #expect(MediaOCR.isNearDuplicate(a, of: b))
        #expect(!MediaOCR.isNearDuplicate(a, of: c))
        #expect(MediaOCR.isNearDuplicate("", of: "  "))                // 都没有字：同一个“无字”画面
        #expect(!MediaOCR.isNearDuplicate("", of: c))
        #expect(MediaOCR.dedupeFrames([a, b, c, c, a]) == [a, c])
    }

    @Test func keyframeTimesCoverFirstLastAndAreCappedAtSix() {
        #expect(MediaOCR.keyframeTimes(duration: 0) == [0])
        #expect(MediaOCR.keyframeTimes(duration: .nan) == [0])
        let long = MediaOCR.keyframeTimes(duration: 120)
        #expect(long.count == 6 && long.first == 0 && abs(long.last! - 119.95) < 0.001)
        #expect(zip(long, long.dropFirst()).allSatisfy { $0 < $1 })
        let short = MediaOCR.keyframeTimes(duration: 1.5)
        #expect(short.count == 2 && short.first == 0)
        #expect(MediaOCR.keyframeTimes(duration: 4).count == 4)
    }

    @Test func mergeKeepsOrderAndCaps() {
        #expect(SceneMapper.merge([[.error, .code], [.code, .document, .person]]) == [.error, .code, .document])
    }

    @Test func mediaSignalsEmptiness() {
        #expect(MediaSignals.empty.isEmpty)
        #expect(!MediaSignals(ocr: "x").isEmpty)
        #expect(!MediaSignals(scene: [.food]).isEmpty)
    }
}
