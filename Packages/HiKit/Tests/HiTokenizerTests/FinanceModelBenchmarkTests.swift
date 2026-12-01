import CoreML
import Foundation
import Testing
@testable import HiCore
@testable import HiPrivacyModel
@testable import HiTokenizer

/// 端到端：Swift 分词 + Core ML + span 解码，在 benchmark v0.2 上算金融字符 F1，应与 Python 评测（pruned_int8 ≈ 0.7115）一致。
/// 需要 HI_TOKEXPORT（含 xlmr-tok.bin、benchmark.json）和 HI_FIN_MODEL（.mlmodelc 或 .mlpackage）。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HI_FIN_MODEL"] != nil))
struct FinanceModelBenchmarkTests {
    struct Bench: Decodable { var documents: [Doc] }
    struct Doc: Decodable { var id: String; var text: String; var finance: [S] }
    struct S: Decodable { var start: Int; var end: Int }

    @Test func charF1MatchesPython() async throws {
        let env = ProcessInfo.processInfo.environment
        let dir = URL(fileURLWithPath: env["HI_TOKEXPORT"]!)
        let tok = try XLMRTokenizer(contentsOf: dir.appendingPathComponent("xlmr-tok.bin"))
        var modelURL = URL(fileURLWithPath: env["HI_FIN_MODEL"]!)
        if modelURL.pathExtension == "mlpackage" { modelURL = try await MLModel.compileModel(at: modelURL) }
        let det = FinanceModelDetector(modelURL: modelURL, tokenizer: tok, computeUnits: .cpuAndGPU)
        let bench = try JSONDecoder().decode(Bench.self, from: Data(contentsOf: dir.appendingPathComponent("benchmark.json")))
        var tp = 0, fp = 0, fn = 0
        let t0 = Date()
        for d in bench.documents {
            // 码点偏移 → UTF-16 偏移
            let scalars = Array(d.text.unicodeScalars)
            var u16 = [Int](repeating: 0, count: scalars.count + 1)
            for (i, s) in scalars.enumerated() { u16[i + 1] = u16[i] + (s.value > 0xFFFF ? 2 : 1) }
            let truth = Set(d.finance.flatMap { u16[$0.start]..<u16[$0.end] })
            let pred = Set(try await det.detect(d.text).flatMap(\.range))
            tp += truth.intersection(pred).count; fp += pred.subtracting(truth).count; fn += truth.subtracting(pred).count
        }
        let p = Double(tp) / Double(max(1, tp + fp)), r = Double(tp) / Double(max(1, tp + fn))
        let f1 = 2 * p * r / max(1e-9, p + r)
        print(String(format: "FIN char P=%.4f R=%.4f F1=%.4f docs=%d secs=%.1f", p, r, f1, bench.documents.count, Date().timeIntervalSince(t0)))
        #expect(abs(f1 - 0.7115) < 0.01)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HI_FIN_MODEL"] != nil))
struct PrivacyEngineTests {
    @Test func engineUpgradesDetectorsWhenReady() async throws {
        let env = ProcessInfo.processInfo.environment
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pe-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent(PrivacyEngine.modelName), withDestinationURL: URL(fileURLWithPath: env["HI_FIN_MODEL"]!))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent(PrivacyEngine.tokenizerName),
                                                   withDestinationURL: URL(fileURLWithPath: env["HI_TOKEXPORT"]!).appendingPathComponent("xlmr-tok.bin"))
        let engine = PrivacyEngine(directory: dir)
        #expect(engine.state == .idle)
        #expect(engine.detectors().count == 1)
        await engine.prewarm(tryNeuralEngine: false)
        #expect(engine.state == .ready)
        let session = RedactionSession(detectors: engine.detectors())
        let r = try await session.redact("Your payroll deposit of $8,450.00 hit account ending 4471 on May 8.")
        print("engine redacted:", r.text, r.findings.map { "\($0.kind.rawValue)=\($0.original)" })
        #expect(!r.text.contains("8,450.00"))
        let mixed = "Your payroll deposit of $8,450.00 hit account ending 4471 on May 8. 本月工资 32,000 元已到账。"
        let spans = try await FinanceModelDetector(modelURL: URL(fileURLWithPath: env["HI_FIN_MODEL"]!),
            tokenizer: XLMRTokenizer(contentsOf: URL(fileURLWithPath: env["HI_TOKEXPORT"]!).appendingPathComponent("xlmr-tok.bin")),
            computeUnits: .cpuAndGPU).detect(mixed)
        let u = Array(mixed.utf16)
        print("spans:", spans.map { "\($0.kind.rawValue)[\($0.range)]=" + String(decoding: u[$0.range], as: UTF16.self) })
        let r2 = try await RedactionSession(detectors: engine.detectors()).redact(mixed)
        print("mixed redacted:", r2.text)
        engine.unload()
        #expect(engine.state == .idle)
    }
}
