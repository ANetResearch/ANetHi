import CoreML
import Foundation

/// 真机模型基准：`… chat.anet.hi --bench`。
/// 读取 Documents/bench/ 下的 *.mlmodelc（开发机用 devicectl 拷入），对每个变体 × 计算单元 × 序列长度
/// 测加载时间、首次推理、稳态平均延迟和内存占用。输出以 "BENCH" 开头。
enum ModelBench {
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("--bench") }
    /// `--bench-model <子串>`、`--bench-units ane|gpu|cpu`
    static func arg(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
    static var filter: String? { arg("--bench-model") }
    static var unitFilter: String? { arg("--bench-units") }

    static func run() async {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("bench")
        let models = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "mlmodelc" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .filter { u in filter.map { u.lastPathComponent.contains($0) } ?? true }
        print("BENCH BEGIN models=\(models.map(\.lastPathComponent)) footprint=\(footprintMB())MB")
        let all: [(String, MLComputeUnits)] = [("ane", .cpuAndNeuralEngine), ("gpu", .cpuAndGPU), ("cpu", .cpuOnly)]
        let units = all.filter { u in unitFilter.map { $0 == u.0 } ?? true }
        for url in models {
            for (uname, u) in units {
                let cfg = MLModelConfiguration()
                cfg.computeUnits = u
                let t0 = Date()
                guard let model = try? await MLModel.load(contentsOf: url, configuration: cfg) else {
                    print("BENCH \(url.lastPathComponent) \(uname) LOAD-FAIL"); continue
                }
                let load = ms(t0)
                let mem = footprintMB()
                for seq in [512, 128] {
                    guard let input = makeInput(model, seq: seq) else { print("BENCH input-fail \(seq)"); continue }
                    do {
                        let t1 = Date(); try predict(model, input); let first = ms(t1)
                        var total = 0.0
                        for _ in 0..<5 { let t = Date(); try predict(model, input); total += ms(t) }
                        print("BENCH \(url.deletingPathExtension().lastPathComponent) \(uname) seq=\(seq) load=\(Int(load))ms first=\(Int(first))ms avg=\(Int(total / 5))ms mem=\(mem)MB")
                    } catch {
                        print("BENCH \(url.lastPathComponent) \(uname) seq=\(seq) PREDICT-FAIL \(error)")
                    }
                }
            }
        }
        print("BENCH END footprint=\(footprintMB())MB")
    }

    /// 随机 token（id 取 5..<30000，已裁剪词表范围内），attention_mask 全 1。
    static func makeInput(_ model: MLModel, seq: Int) -> MLFeatureProvider? {
        var dict: [String: MLFeatureValue] = [:]
        for (name, desc) in model.modelDescription.inputDescriptionsByName {
            guard let arr = try? MLMultiArray(shape: [1, NSNumber(value: seq)], dataType: desc.multiArrayConstraint?.dataType ?? .int32) else { return nil }
            for i in 0..<seq {
                let v: Int32 = name.contains("mask") ? 1 : (i == 0 ? 0 : (i == seq - 1 ? 2 : Int32.random(in: 5..<30000)))
                arr[i] = NSNumber(value: v)
            }
            dict[name] = MLFeatureValue(multiArray: arr)
        }
        return try? MLDictionaryFeatureProvider(dictionary: dict)
    }

    /// 同步推理（在同步函数里调用，避免选中 async 重载带来的跨 actor 传递）。
    static func predict(_ m: MLModel, _ i: MLFeatureProvider) throws { _ = try m.prediction(from: i) }

    static func ms(_ d: Date) -> Double { Date().timeIntervalSince(d) * 1000 }

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }
}
