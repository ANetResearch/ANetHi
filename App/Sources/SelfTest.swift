import ActivityKit
import AVFoundation
import Foundation
import HiCore
import HiLLM
import Photos
import Speech

/// 真机自检：`devicectl device process launch … chat.anet.hi --selftest`。
/// 不弹任何系统授权框；结果打印到控制台（以 SELFTEST 开头）并写到 Documents/selftest.json。
/// 测试素材（可选）由开发机用 devicectl 拷到 App 的 Documents/：selftest-zh.m4a、selftest-ocr.png。
@MainActor
enum SelfTest {
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("--selftest") || ModelBench.requested }

    struct Check: Codable { var name: String; var ok: Bool; var detail: String; var ms: Int }

    static func run(model: AppModel) async {
        if ModelBench.requested { await ModelBench.run(); return }
        var results: [Check] = []
        func record(_ name: String, _ body: () async throws -> String) async {
            let t0 = Date()
            do {
                let d = try await body()
                results.append(.init(name: name, ok: true, detail: d, ms: Int(Date().timeIntervalSince(t0) * 1000)))
            } catch {
                results.append(.init(name: name, ok: false, detail: "\(error)", ms: Int(Date().timeIntervalSince(t0) * 1000)))
            }
            let r = results.last!
            print("SELFTEST \(r.ok ? "PASS" : "FAIL") \(r.name) (\(r.ms)ms): \(r.detail)")
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        print("SELFTEST BEGIN device=\(UIDeviceInfo.summary)")

        await record("vault") {
            let item = MemoryItem(kind: .text, entry: .hiInput, title: "selftest", userText: "自检：KV Cache 共享方案")
            try model.vault.upsert(item)
            let hits = try model.vault.search("共享方案")
            try model.vault.delete(id: item.id)
            return "hits=\(hits.count) total=\(try model.vault.count())"
        }

        await record("appgroup.spool") {
            let c = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: HiPaths.appGroup)
            guard c != nil else { throw E("App Group 容器不可用") }
            let e = Spool.Entry(kind: .text, entry: .shortcut, userText: "selftest spool")
            try HiPaths.spool.write(e)
            let drained = Ingestor(vault: model.vault, spool: HiPaths.spool).drain()
            for d in drained where d.id == e.id { try model.vault.delete(id: d.id) }
            return "container=ok drained=\(drained.count)"
        }

        await record("llm.intent") {
            guard let brain = model.brain else { throw E("模型未配置") }
            let g = try await brain.guessIntent("帮我把这个开源项目拉下来在服务器上跑一下")
            return "\(g.intent.rawValue) conf=\(g.confidence) title=\(g.title ?? "")"
        }

        await record("llm.ask") {
            guard let brain = model.brain else { throw E("模型未配置") }
            let tmp = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("st-\(UUID())"))
            try tmp.upsert(MemoryItem(kind: .voice, entry: .actionButton, title: "推理讨论", userText: "决定 KV Cache 共享先用分页方案，电话 13812345678"))
            var a = ""
            for try await p in try await brain.ask("KV Cache 共享怎么定的？", vault: tmp) { a = p }
            return String(a.prefix(80))
        }

        await record("privacy.model") {
            await model.privacy.prewarm()
            guard model.privacy.state == .ready else { throw E("state=\(model.privacy.state)") }
            let s = RedactionSession(detectors: model.privacy.detectors())
            let t0 = Date()
            let r = try await s.redact("Your payroll deposit of $8,450.00 hit account ending 4471 on May 8. 本月工资 32,000 元已到账。")
            let t1 = Date()
            _ = try await s.redact("本月工资 32,000 元已到账。")
            let shortMs = Int(Date().timeIntervalSince(t1) * 1000)
            for _ in 0..<240 where model.privacy.backend == .gpu && !model.privacy.warmReport.contains("ane") { try await Task.sleep(for: .milliseconds(500)) }
            return "backend=\(model.privacy.backend.rawValue) warm[\(model.privacy.warmReport)] redact=\(Int(t1.timeIntervalSince(t0) * 1000))ms short=\(shortMs)ms \(r.text)"
        }

        await record("speech.locale") {
            let loc = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-CN"))
            let installed = await SpeechTranscriber.installedLocales.map(\.identifier)
            return "zh-CN→\(loc?.identifier ?? "nil") installed=\(installed.prefix(8))"
        }

        let audio = docs.appendingPathComponent("selftest-zh.m4a")
        if FileManager.default.fileExists(atPath: audio.path) {
            await record("speech.transcribe.zh") {
                let text = try await Transcriber.transcribe(url: audio)
                return text.isEmpty ? "（空）" : text
            }
        }

        let img = docs.appendingPathComponent("selftest-ocr.png")
        if let data = try? Data(contentsOf: img) {
            await record("vision.ocr") {
                let t = await ScreenshotIngestor.ocr(data) ?? ""
                return String(t.replacingOccurrences(of: "\n", with: " | ").prefix(160))
            }
        }

        await record("photos.auth") { "\(PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue) (0未决定 1受限 2拒绝 3允许 4有限)" }
        await record("mic.auth") { "\(AVAudioApplication.shared.recordPermission.rawValue)" }
        await record("liveactivity.enabled") { "\(ActivityAuthorizationInfo().areActivitiesEnabled)" }
        await record("sck.available") { "\(model.showTell.isSupported)" }

        // 规格 4.3：代码里能提交的每个后台任务标识符都要匹配 Info.plist 的 BGTaskSchedulerPermittedIdentifiers（通配 `chat.anet.hi.run.*`）。
        await record("bg.identifiers") {
            let permitted = Bundle.main.infoDictionary?["BGTaskSchedulerPermittedIdentifiers"] as? [String] ?? []
            let m = BackgroundTaskCoordinator.identifiersMatchPlist(permitted)
            guard m.ok else { throw E("not in the plist: \(m.missing)") }
            return "permitted=\(permitted.count)"
        }
        #if DEBUG
        // 规格 7.4：假节点 + 假内核上跑一次 refresh 唤醒。
        await record("harness.selftest") {
            guard await HarnessSelfTest.run() else { throw E("see HARNESSTEST lines") }
            return "HARNESSTEST PASS"
        }
        #endif

        if let data = try? JSONEncoder().encode(results) { try? data.write(to: docs.appendingPathComponent("selftest.json")) }
        print("SELFTEST END pass=\(results.filter(\.ok).count)/\(results.count)")
    }

    struct E: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }
}

enum UIDeviceInfo {
    static var summary: String {
        var sys = utsname(); uname(&sys)
        let machine = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(machine) iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }
}
