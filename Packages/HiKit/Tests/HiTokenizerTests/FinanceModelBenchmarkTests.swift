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
