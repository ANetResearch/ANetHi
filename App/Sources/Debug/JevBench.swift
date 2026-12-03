#if DEBUG
import CoreML
import Foundation
import HiDesign
import HiIntent
import Observation
import SwiftUI

/// 仅 DEBUG：`-HiFixture jev-bench`（或 `-HiScene jev-bench`）。对 Jev 意图模型跑固定的 10 个输入 x 5 轮 = 50 次判别，
/// 对每种计算单元（CPU / CPU+GPU / CPU+ANE）各量一遍，屏幕上显示 p50 / p90、计算单元、加载耗时和模型 sha。
/// 用途：真机上选计算单元、核对 A15 延迟目标（规格 §5：p50 <= 60 ms）；模拟器上只验证流程（模拟器没有 ANE / GPU 的真实性能）。
/// 跑完才写 ready 标记（场景处理器等它）；`-HiBenchUnits cpu,gpu,ane` 可只跑其中几种。
@MainActor
@Observable
final class JevBenchModel {
    static let shared = JevBenchModel()

    struct Row: Identifiable {
        var id: String { units }
        var units: String
        var load = "–"
        var p50 = "–"
        var p90 = "–"
        var tokenize = "–"
        var shapes = "–"
        var note = ""
    }

    private(set) var rows: [Row] = []
    private(set) var finished = false
    private(set) var running = false
    private(set) var header = "Loading"
    private(set) var modelLine = ""
    private(set) var footer = ""
    private var started = false

    nonisolated static let rounds = 5

    /// 固定输入（中英、媒体、舞台、超长），顺序固定，保证不同设备 / 不同单元可比。
    nonisolated static let contexts: [DecisionContext] = [
        DecisionContext(text: "停车在B2-35"),
        DecisionContext(via: .shortcut, stage: .taskRunning, stageAge: .hour, last: .app, lastAge: .min, agents: .both, text: "明早八点提醒我交报告"),
        DecisionContext(text: "我上次停车在哪"),
        DecisionContext(agents: .phone, text: "explain HPKE in one paragraph"),
        DecisionContext(agents: .both, text: "帮我把这周的笔记整理成周报"),
        DecisionContext(stage: .approval, stageAge: .now, agents: .computer, text: "可以"),
        DecisionContext(text: "切换到中文"),
        DecisionContext(via: .share, att: ["screenshot"], ocr: "Error: connection refused 无法连接服务器 (code 61)", scene: ["error", "code"], text: "怎么办"),
        DecisionContext(via: .voice, stage: .note, stageAge: .min, text: "嗯 那个 就是 老王说周三开会改下午三点"),
        DecisionContext(text: String(repeating: "Notes from the planning call about the launch checklist, 还有预算和排期的几个问题。", count: 6)),
    ]

    private static func requestedUnits() -> [(String, MLComputeUnits)] {
        let all: [(String, MLComputeUnits)] = [("cpu", .cpuOnly), ("gpu", .cpuAndGPU), ("ane", .cpuAndNeuralEngine)]
        guard let a = DebugScenes.arg("-HiBenchUnits") else { return all }
        let want = Set(a.split(separator: ",").map(String.init))
        return all.filter { want.contains($0.0) }
    }

    func run() async {
        guard !started else { return }
        started = true
        running = true
        defer { running = false; finished = true }
        let device = Self.deviceName()
        guard let dir = IntentEngine.modelDirectory() else {
            header = device
            modelLine = "No model in this build"
            footer = "Run scripts/fetch-models.sh and rebuild."
            return
        }
        header = device
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("HiIntent", isDirectory: true)
        let units = Self.requestedUnits()
        rows = units.map { Row(units: $0.0, note: "waiting") }
        for (i, (name, mu)) in units.enumerated() {
            rows[i].note = "loading"
            let decider = JevDecider(directory: dir, computeUnits: mu, cacheDirectory: cache)
            do {
                try await decider.prewarm()
                if let cfg = await decider.config {
                    modelLine = "sha \(cfg.shortModelSHA) · \(cfg.quant) · \(cfg.layersUsed) layers · \(cfg.backbone.split(separator: "@").first.map(String.init) ?? cfg.backbone)"
                }
                rows[i].load = String(format: "%.2f s", await decider.lastLoadSeconds ?? 0)
                rows[i].note = "running"
                for c in Self.contexts.prefix(3) { _ = try await decider.predict(c) }      // 预热，不计入
                var total: [Double] = [], tok: [Double] = [], shapes: [Int: Int] = [:]
                for r in 0..<Self.rounds {
                    for c in Self.contexts {
                        let out = try await decider.predictWithTimings(c)
                        total.append(out.decision.latencyMs); tok.append(out.timings.tokenizeMs); shapes[out.timings.shape, default: 0] += 1
                        if r == 0, total.count == 1 { rows[i].note = "running" }
                    }
                }
                rows[i].p50 = String(format: "%.1f ms", Self.pct(total, 0.5))
                rows[i].p90 = String(format: "%.1f ms", Self.pct(total, 0.9))
                rows[i].tokenize = String(format: "%.2f ms", Self.pct(tok, 0.5))
                rows[i].shapes = shapes.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: " ")
                rows[i].note = "\(total.count) decisions"
                print("JEVBENCH \(device) units=\(name) load=\(rows[i].load) p50=\(rows[i].p50) p90=\(rows[i].p90) tokenize_p50=\(rows[i].tokenize) shapes=\(rows[i].shapes)")
            } catch {
                rows[i].note = "failed: \(error)"
                print("JEVBENCH units=\(name) FAILED \(error)")
            }
            await decider.unload()
        }
        #if targetEnvironment(simulator)
        footer = "Simulator: compute units are not real here. Run on the phone."
        #else
        footer = "Target: p50 <= 60 ms on A15 (spec 5)."
        #endif
    }

    nonisolated static func pct(_ xs: [Double], _ p: Double) -> Double {
        let s = xs.sorted()
        return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * p))]
    }

    nonisolated static func deviceName() -> String {
        var u = utsname(); uname(&u)
        let machine = withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let id = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(id) · iOS \(v.majorVersion).\(v.minorVersion)"
    }
}

enum JevBench {
    @MainActor static func register() {
        DebugScenes.registerGallery(name: "jev-bench") { _ in AnyView(JevBenchView()) }
        DebugScenes.register(name: "jev-bench") { _ in
            await JevBenchModel.shared.run()      // 跑完再写 ready 标记
        }
    }
}

private struct JevBenchView: View {
    private let m = JevBenchModel.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Jev bench").font(.sh(.xl, .semibold)).tracking(-0.2).foregroundStyle(Color.sh.foreground)
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.header).font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
                    if !m.modelLine.isEmpty { Text(m.modelLine).font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground) }
                    Text("\(JevBenchModel.contexts.count) fixed inputs x \(JevBenchModel.rounds) rounds = \(JevBenchModel.contexts.count * JevBenchModel.rounds) decisions per compute unit")
                        .font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground)
                }
                ShTable(caption: m.running ? "Running" : (m.finished ? "Done" : "Waiting"),
                        columns: [ShTableColumn(title: "Units", mono: true), ShTableColumn(title: "p50", alignment: .trailing, mono: true),
                                  ShTableColumn(title: "p90", alignment: .trailing, mono: true)]) {
                    ForEach(m.rows) { r in ShTableRow([r.units, r.p50, r.p90]) }
                }
                ShTable(columns: [ShTableColumn(title: "Units", mono: true), ShTableColumn(title: "Load", alignment: .trailing, mono: true),
                                  ShTableColumn(title: "Tokenize p50", alignment: .trailing, mono: true)]) {
                    ForEach(m.rows) { r in ShTableRow([r.units, r.load, r.tokenize]) }
                }
                ForEach(m.rows.filter { !$0.note.isEmpty }) { r in
                    Text("\(r.units): \(r.note)\(r.shapes == "–" ? "" : " · shapes " + r.shapes)").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
                }
                if !m.footer.isEmpty { Text(m.footer).font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
        }
        .background(Color.sh.background)
    }
}
#endif
