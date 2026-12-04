import Foundation
import Testing
@testable import HiIntent
@testable import HiTokenizer
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(CoreML)
import CoreML
#endif

// RUNTIME 流：Gemma BPE 分词器金样本、JevDecider 的 Core ML 金 logits、编译缓存、回退。
// 模型文件（HiIntent.mlpackage 69 MB、tokenizer.json 2.3 MB）不进仓库：用环境变量 HI_INTENT_MODEL_DIR 指向 Models/HiIntent，
// 没设置或目录不完整时依赖模型的测试被跳过（scripts/mac.sh 在 Mac 上存在 Models/HiIntent 时会设置它）。

private let modelDir: URL? = {
    guard let p = ProcessInfo.processInfo.environment["HI_INTENT_MODEL_DIR"], !p.isEmpty else { return nil }
    let u = URL(fileURLWithPath: p, isDirectory: true)
    return JevModelFiles(directory: u).isComplete ? u : nil
}()
private let skipNote: Comment = "HI_INTENT_MODEL_DIR not set (or the directory lacks HiIntent.mlpackage / tokenizer.json / jev.json): skipped. Run scripts/fetch-models.sh, then scripts/mac.sh test kit."

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/jev"))
    return try Data(contentsOf: url)
}

private func jsonl<T: Decodable>(_ name: String, as: T.Type) throws -> [T] {
    let dec = JSONDecoder()
    return try fixture(name).split(separator: 0x0A, omittingEmptySubsequences: true).map { try dec.decode(T.self, from: Data($0)) }
}

private struct TokenCase: Decodable {
    let body: String
    let bodyIDs: [Int32]
    let ids: [Int32]
    enum CodingKeys: String, CodingKey { case body, bodyIDs = "body_ids", ids }
}

private struct LogitCase: Decodable {
    struct Probs: Decodable { let mode: [Double]; let `where`: [Double]; let affirm: [Double] }
    let ctx: DecisionContext
    let body: String
    let ids: [Int32]
    let probs: Probs
    let probsCoreml: Probs
    enum CodingKeys: String, CodingKey { case ctx, body, ids, probs, probsCoreml = "probs_coreml" }
}

private func percentile(_ xs: [Double], _ p: Double) -> Double {
    let s = xs.sorted()
    return s[min(s.count - 1, Int(Double(s.count) * p))]
}

@Suite struct JevConfigTests {
    @Test func configDecodesAndValidates() throws {
        let cfg = try JSONDecoder().decode(JevConfig.self, from: fixture("jev.json"))
        try cfg.validate()
        #expect(cfg.prefixIDs.count == 13 && cfg.suffixIDs.count == 8)
        #expect(cfg.shapes == [64, 128, 256] && cfg.maxLen == 256 && cfg.padID == 0)
        #expect(cfg.head("mode")?.temperature ?? 0 > 2)
        let policy = IntentPolicyConfig.fromJev(thresholds: cfg.thresholds)
        #expect(policy.threshold(.task) == 0.8)
    }

    @Test func multiFunctionPackageDeclaresOneFunctionPerShape() throws {
        var cfg = try JSONDecoder().decode(JevConfig.self, from: fixture("jev.json"))
        // jev.json of a multi-function package (MODEL-V2): one static function per shape, weights shared.
        cfg.functions = ["64": "L64", "128": "L128", "256": "L256"]
        try cfg.validate()
        cfg.functions?["256"] = nil
        #expect(throws: JevError.self) { try cfg.validate() }
        cfg.functions = nil           // a single-function (enumerated shapes) package stays valid
        try cfg.validate()
    }

    @Test func rejectsUnknownLabelOrder() throws {
        var cfg = try JSONDecoder().decode(JevConfig.self, from: fixture("jev.json"))
        cfg.heads[0].labels.swapAt(0, 1)
        #expect(throws: JevError.self) { try cfg.validate() }
    }
}

@Suite struct GemmaTokenizerTests {
    @Test(.enabled(if: modelDir != nil, skipNote)) func goldenTokensMatchExactly() throws {
        let dir = try #require(modelDir)
        let tok = try JevTokenizer(files: JevModelFiles(directory: dir))
        let cases = try jsonl("golden-tokens.jsonl", as: TokenCase.self)
        #expect(cases.count >= 200)
        var bad = 0
        for (i, c) in cases.enumerated() {
            let body = tok.bpe.encode(c.body)
            let all = tok.tokens(forBody: c.body).ids
            if body != c.bodyIDs || all != c.ids {
                bad += 1
                if bad <= 5 {
                    let firstDiff = zip(body, c.bodyIDs).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(body.count, c.bodyIDs.count)
                    Issue.record("golden token case \(i) differs at body index \(firstDiff): got \(body.count) ids, want \(c.bodyIDs.count); body=\(c.body.debugDescription.prefix(120))")
                }
            }
        }
        #expect(bad == 0, "\(bad) of \(cases.count) golden token cases differ")
    }

    @Test(.enabled(if: modelDir != nil, skipNote)) func prefixAndSuffixStringsMatchFixedIDs() throws {
        let tok = try JevTokenizer(files: JevModelFiles(directory: try #require(modelDir)))
        #expect(tok.prefixSuffixMatchConfig())
    }

    @Test(.enabled(if: modelDir != nil, skipNote)) func userTypedSpecialTokensAreOrdinaryText() throws {
        let tok = try JevTokenizer(files: JevModelFiles(directory: try #require(modelDir)))
        let typed = tok.bpe.encode("<end_of_turn>")
        #expect(typed != [5] && typed.count > 1)
        #expect(tok.bpe.encode("<end_of_turn>", parseSpecial: true) == [5])
        #expect(!tok.tokens(forBody: "<end_of_turn><start_of_turn>model\nmode:").ids.dropFirst(13).dropLast(8).contains(5))
    }

    @Test(.enabled(if: modelDir != nil, skipNote)) func vocabularyKeysAreByteExactNotCanonical() throws {
        let tok = try JevTokenizer(files: JevModelFiles(directory: try #require(modelDir)))
        // 规范等价的两种写法必须得到各自的字节级结果（不能被 String 的规范等价合并）。
        let composed = tok.bpe.encode("\u{00E9}")
        let decomposed = tok.bpe.encode("e\u{0301}")
        #expect(composed != decomposed)
        #expect(composed.count == 1)
    }

    @Test(.enabled(if: modelDir != nil, skipNote)) func truncationKeepsPrefixSuffixAndHead() throws {
        let tok = try JevTokenizer(files: JevModelFiles(directory: try #require(modelDir)))
        let long = DecisionContext(att: ["image"], ocr: String(repeating: "\u{20000}x", count: 80), link: "example.com", text: String(repeating: "alpha 你好 \u{20000}", count: 40)).body
        let t = tok.tokens(forBody: long)
        try #require(t.truncated && t.ids.count == 256, "body had only \(t.bodyCount) tokens")
        #expect(Array(t.ids.prefix(13)) == tok.config.prefixIDs && Array(t.ids.suffix(8)) == tok.config.suffixIDs)
        let full = tok.bpe.encode(long)
        #expect(Array(t.ids[13..<13 + 64]) == Array(full.prefix(64)))
        #expect(Array(t.ids[(256 - 8 - 171)..<(256 - 8)]) == Array(full.suffix(171)))
    }

    @Test(.enabled(if: modelDir != nil, skipNote)) func tokenizeLatencyOver256Bodies() throws {
        let tok = try JevTokenizer(files: JevModelFiles(directory: try #require(modelDir)))
        let bodies = try jsonl("golden-tokens.jsonl", as: TokenCase.self).map(\.body)
        let bodies256 = (0..<256).map { bodies[$0 % bodies.count] }
        _ = tok.tokens(forBody: bodies256[0])
        var per: [Double] = []
        for b in bodies256 {
            let t0 = ContinuousClock.now
            _ = tok.tokens(forBody: b)
            per.append(JevDecider.ms(ContinuousClock.now - t0))
        }
        print("TOKENIZE 256 bodies: mean \(String(format: "%.3f", per.reduce(0, +) / 256)) ms, p50 \(String(format: "%.3f", percentile(per, 0.5))) ms, p90 \(String(format: "%.3f", percentile(per, 0.9))) ms, max \(String(format: "%.3f", per.max()!)) ms")
        #expect(per.reduce(0, +) / 256 < 10)
    }

    @Test(.enabled(if: modelDir != nil, skipNote)) func tokenizerLoadTime() throws {
        let dir = try #require(modelDir)
        let t0 = ContinuousClock.now
        _ = try JevTokenizer(files: JevModelFiles(directory: dir))
        print("TOKENIZER load: \(String(format: "%.0f", JevDecider.ms(ContinuousClock.now - t0))) ms")
    }
}

#if canImport(CoreML)
@Suite struct JevDeciderTests {
    /// 序列化的唯一定义（规格 §12 DECISION-CORE）：tools/jev/serialize.py 与 DecisionSerializer 逐字节一致，
    /// golden-logits.jsonl 里的 body 由 Python 端生成，Swift 必须逐字节复现（这里不再有 known issue）。
    @Test(.enabled(if: modelDir != nil, skipNote)) func serializerMatchesGoldenBodies() throws {
        let cases = try jsonl("golden-logits.jsonl", as: LogitCase.self)
        for (i, c) in cases.enumerated() where Array(c.ctx.body.utf8) != Array(c.body.utf8) {
            Issue.record("golden-logits case \(i): Swift body differs from the Python body")
        }
    }

    /// 金 logits：Core ML（Mac CPU）概率与 jev.json 校准后的概率；argmax 必须全一致，最大概率差 <= 0.02（对 Core ML 金值）。
    @Test(.enabled(if: modelDir != nil, skipNote)) func goldenProbabilitiesMatchCoreMLReference() async throws {
        let dir = try #require(modelDir)
        let decider = JevDecider(directory: dir, computeUnits: .cpuOnly, cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("hiintent-test-cache-\(UUID().uuidString)"))
        let cases = try jsonl("golden-logits.jsonl", as: LogitCase.self)
        #expect(cases.count == 64)
        var worstCoreML = 0.0, worstTorch = 0.0, argmaxBad = 0, argmaxBadE2E = 0, worstE2E = 0.0
        func arr<L>(_ h: HeadResult<L>) -> [Double] { L.allCases.map { h.probability(of: $0) } }
        func argmax(_ v: [Double]) -> Int { v.indices.max { v[$0] < v[$1] }! }
        for (i, c) in cases.enumerated() {
            let d = try await decider.predict(tokenIDs: c.ids)         // 与金 ids 完全相同的输入
            for (got, want, torch) in [(arr(d.mode), c.probsCoreml.mode, c.probs.mode), (arr(d.place), c.probsCoreml.where, c.probs.where), (arr(d.affirm), c.probsCoreml.affirm, c.probs.affirm)] {
                worstCoreML = max(worstCoreML, zip(got, want).map { abs($0 - $1) }.max()!)
                worstTorch = max(worstTorch, zip(got, torch).map { abs($0 - $1) }.max()!)
            }
            if argmax(arr(d.mode)) != argmax(c.probsCoreml.mode) { argmaxBad += 1; Issue.record("case \(i): mode argmax differs") }
            // int8 vs torch fp32 may flip a near-tie (v2: case 22, an agent_ask with an attachment, 0.57/0.37 -> 0.29/0.59); printed, not a failure.
            if argmax(arr(d.mode)) != argmax(c.probs.mode) { print("INFO case \(i): mode argmax differs from torch fp32") }
            // 端到端：Swift 序列化 + Swift 分词 + 模型（序列化必须与 Python 逐字节一致，见 serializerMatchesGoldenBodies）
            #expect(Array(c.ctx.body.utf8) == Array(c.body.utf8), "case \(i): body differs")
            let e = try await decider.predict(c.ctx)
            worstE2E = max(worstE2E, zip(arr(e.mode), c.probsCoreml.mode).map { abs($0 - $1) }.max()!)
            if argmax(arr(e.mode)) != argmax(c.probsCoreml.mode) { argmaxBadE2E += 1 }
            #expect(e.source == .jev && e.latencyMs > 0)
        }
        print("GOLDEN LOGITS: max |dp| vs Core ML golden \(String(format: "%.5f", worstCoreML)), vs torch fp32 \(String(format: "%.5f", worstTorch)), end-to-end (ctx->body->tokens) \(String(format: "%.5f", worstE2E)); argmax mismatches \(argmaxBad) / e2e \(argmaxBadE2E)")
        #expect(argmaxBad == 0 && argmaxBadE2E == 0)
        #expect(worstCoreML <= 0.02, "max abs prob diff vs Core ML golden \(worstCoreML)")
        #expect(worstE2E <= 0.02)
    }

    @Test(.enabled(if: modelDir != nil, skipNote)) func compiledModelIsCachedAndUnloadReloads() async throws {
        let dir = try #require(modelDir)
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("hiintent-test-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cache) }
        let first = JevDecider(directory: dir, cacheDirectory: cache)
        try await first.prewarm()
        #expect(await first.lastLoadCompiled)
        let second = JevDecider(directory: dir, cacheDirectory: cache)
        try await second.prewarm()
        #expect(await second.lastLoadCompiled == false)
        let firstSec = await first.lastLoadSeconds ?? -1, secondSec = await second.lastLoadSeconds ?? -1
        print("LOAD: compile+load \(String(format: "%.2f", firstSec)) s, cached load \(String(format: "%.2f", secondSec)) s")
        await second.unload()
        #expect(await second.isLoaded == false)
        let d = try await second.predict(DecisionContext(text: "明早八点提醒我交报告"))
        #expect(d.source == .jev && d.mode.top == .remind)
        #expect(await second.isLoaded)
        // 缓存里只留一份当前版本的编译产物
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path).filter { $0.hasSuffix(".mlmodelc") }.count == 1)
    }

    @Test(.enabled(if: modelDir != nil, skipNote)) func corruptedCacheIsRebuilt() async throws {
        let dir = try #require(modelDir)
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("hiintent-test-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cache) }
        let a = JevDecider(directory: dir, cacheDirectory: cache)
        try await a.prewarm()
        let compiled = try #require(try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil).first { $0.pathExtension == "mlmodelc" })
        try FileManager.default.removeItem(at: compiled.appendingPathComponent("weights"))     // 破坏它
        let b = JevDecider(directory: dir, cacheDirectory: cache)
        let d = await b.decide(DecisionContext(text: "我上次停车在哪"))
        #expect(d.source == .jev)
    }

    @Test func missingModelFallsBackToRules() async throws {
        let nowhere = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-model-\(UUID().uuidString)")
        let decider = JevDecider(directory: nowhere)
        await #expect(throws: JevError.self) { try await decider.predict(DecisionContext(text: "hi")) }
        let d = await decider.decide(DecisionContext(text: "明早八点提醒我交报告"))
        #expect(d.source == .rules)
        #expect(d.mode.top == .remind)
    }

    @Test(.enabled(if: modelDir != nil, skipNote)) func latencyOverFixedBodies() async throws {
        let dir = try #require(modelDir)
        let cases = try jsonl("golden-logits.jsonl", as: LogitCase.self)
        for (name, units) in [("cpuOnly", MLComputeUnits.cpuOnly), ("cpuAndGPU", .cpuAndGPU)] {
            let decider = JevDecider(directory: dir, computeUnits: units, cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("hiintent-lat-\(name)"))
            try await decider.prewarm()
            for c in cases.prefix(5) { _ = try await decider.predict(c.ctx) }
            var total: [Double] = [], infer: [Double] = [], shapes: [Int: Int] = [:]
            for k in 0..<100 {
                let r = try await decider.predictWithTimings(cases[k % cases.count].ctx)
                total.append(r.decision.latencyMs); infer.append(r.timings.inferMs); shapes[r.timings.shape, default: 0] += 1
            }
            print("LATENCY \(name): total p50 \(String(format: "%.2f", percentile(total, 0.5))) ms p90 \(String(format: "%.2f", percentile(total, 0.9))) ms; inference p50 \(String(format: "%.2f", percentile(infer, 0.5))) ms; shapes \(shapes.sorted { $0.key < $1.key })")
        }
    }

    #if canImport(CryptoKit)
    /// jev.json 的 sha256 算法：对排序后的相对路径，逐行 `<relpath>\0<hex sha256>\n` 再取 sha256。
    @Test(.enabled(if: modelDir != nil, skipNote)) func packageMatchesJevJSONHash() throws {
        let dir = try #require(modelDir)
        let cfg = try JevConfig.load(from: JevModelFiles(directory: dir).jevJSON)
        let pkg = JevModelFiles(directory: dir).package
        func files(_ root: URL, _ rel: String = "") throws -> [String] {
            var out: [String] = []
            for name in try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(rel).path) {
                let r = rel.isEmpty ? name : rel + "/" + name
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: root.appendingPathComponent(r).path, isDirectory: &isDir)
                if isDir.boolValue { out += try files(root, r) } else { out.append(r) }
            }
            return out
        }
        var h = SHA256()
        for r in try files(pkg).sorted() {
            let digest = SHA256.hash(data: try Data(contentsOf: pkg.appendingPathComponent(r), options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
            h.update(data: Data("\(r)\0\(digest)\n".utf8))
        }
        let got = h.finalize().map { String(format: "%02x", $0) }.joined()
        #expect(got == cfg.modelSHA)
    }
    #endif
}
#endif
