import Foundation
import SQLite3
import Testing
@testable import HiCore

let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
let fixedNow: Date = utc.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15))!

func tmpDir() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("hi-\(UUID().uuidString)") }
func mkStore(_ vault: Vault? = nil, now: Date = fixedNow) throws -> NoteStore {
    let v = try vault ?? Vault(directory: tmpDir())
    let s = NoteStore(vault: v, calendar: utc, clock: { now })
    return s
}
func perfLog(_ line: String) {
    print("PERF " + line)
    if let p = ProcessInfo.processInfo.environment["HI_PERF_OUT"] {
        if let h = FileHandle(forWritingAtPath: p) { h.seekToEndOfFile(); h.write(Data((line + "\n").utf8)); try? h.close() }
        else { try? Data((line + "\n").utf8).write(to: URL(fileURLWithPath: p)) }
    }
}
func ms(_ body: () async throws -> Void) async rethrows -> Double {
    let t0 = ContinuousClock.now
    try await body()
    let d = ContinuousClock.now - t0
    return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
}

@Suite struct MigrationTests {
    /// 手工构造 v1 库（迁移前的 schema，user_version=0），含 FTS 与 kv。
    func makeV1(_ dir: URL, count: Int) throws {
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("files"), withIntermediateDirectories: true)
        var db: OpaquePointer?
        #expect(sqlite3_open(dir.appendingPathComponent("vault.sqlite").path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let schema = """
        CREATE TABLE memories(id TEXT PRIMARY KEY, captured_at REAL NOT NULL, kind TEXT NOT NULL, json TEXT NOT NULL);
        CREATE INDEX memories_time ON memories(captured_at DESC);
        CREATE VIRTUAL TABLE memories_fts USING fts5(id UNINDEXED, title, user_text, content_text, url, tokenize = 'trigram');
        CREATE TABLE kv(k TEXT PRIMARY KEY, v TEXT NOT NULL);
        INSERT INTO kv VALUES('screenshots.watermark','123');
        """
        #expect(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
        for i in 0..<count {
            // v1 JSON 没有 deletedAt 字段。
            let id = "mem_old\(i)"
            let t = 1_700_000_000.0 + Double(i) * 60
            let json = #"{"id":"\#(id)","kind":"text","capturedAt":\#(t - 978_307_200),"entry":"hi_input","title":"旧记忆 \#(i)","userText":"共享方案 \#(i)","assets":[],"privacy":0,"status":"ready"}"#
            let esc = json.replacingOccurrences(of: "'", with: "''")
            #expect(sqlite3_exec(db, "INSERT INTO memories VALUES('\(id)', \(t), 'text', '\(esc)'); INSERT INTO memories_fts VALUES('\(id)','旧记忆 \(i)','共享方案 \(i)','','');", nil, nil, nil) == SQLITE_OK)
        }
    }

    @Test func v1ToV2IsLossless() throws {
        let dir = tmpDir()
        try makeV1(dir, count: 25)
        let v = try Vault(directory: dir)
        #expect(try v.userVersion() == Vault.schemaVersion)
        #expect(try v.count() == 25)
        #expect(try v.search("共享方案").count == 25 || (try v.search("共享方案", limit: 100).count == 25))
        let m = try v.get(id: "mem_old3")
        #expect(m?.userText == "共享方案 3")
        #expect(m?.deletedAt == nil)
        #expect(try v.value(for: "screenshots.watermark") == "123")
        // 新表可用
        try v.upsert(TaskRecord(title: "t", state: .queued))
        #expect(try v.tasks().count == 1)
        // 重开不重复迁移
        let v2 = try Vault(directory: dir)
        #expect(try v2.count() == 25)
        #expect(try v2.tasks().count == 1)
        // 迁移后旧条可软删除、恢复
        try v2.softDelete(id: "mem_old3")
        #expect(try v2.count() == 24)
        #expect(try v2.trashed().count == 1)
        try v2.restore(id: "mem_old3")
        #expect(try v2.count() == 25)
    }

    @Test func freshVaultIsV2() throws {
        let v = try Vault(directory: tmpDir())
        #expect(try v.userVersion() == 2)
    }
}

@Suite struct SaveBeforeUnderstandingTests {
    @Test func submitTextIsFastAndDurable() async throws {
        let dir = tmpDir()
        let store = try mkStore(Vault(directory: dir))
        store.detectsDates = false
        _ = await store.window(around: fixedNow, filter: .all)
        var worst = 0.0, total = 0.0
        var ids: [String] = []
        for i in 0..<50 {
            var id = ""
            let t = await ms { id = await store.submitText("周五前把 demo 发给小林 \(i)", attachments: []) }
            ids.append(id); worst = max(worst, t); total += t
        }
        perfLog("submitText x50: mean \(String(format: "%.2f", total / 50)) ms, max \(String(format: "%.2f", worst)) ms")
        #expect(worst < 50)
        await store.waitForEnrichment()
        // “杀进程”：另开一个 Vault 实例读同一目录，条仍在。
        let reopened = try Vault(directory: dir)
        for id in ids { #expect(try reopened.get(id: id)?.userText != nil) }
    }

    @Test func userTextIsNeverOverwritten() async throws {
        let store = try mkStore()
        store.detectsDates = true
        store.enrichers = [{ item in
            EnrichmentOutput(title: "被模型改写的标题", notes: [.init(kind: .rewrite, text: "改写后的话"), .init(kind: .suggest, text: "建议")])
        }]
        let original = "周五前把 demo 发给小林"
        let id = await store.submitText(original, attachments: [])
        await store.waitForEnrichment()
        func userText() throws -> String? { try store.vault.get(id: id)?.userText }
        #expect(try userText() == original)
        let anns = try store.vault.annotations(forRefs: [id])[id] ?? []
        #expect(anns.contains { $0.kind == .rewrite })
        for a in anns {
            store.acceptAnnotation(a.id); #expect(try userText() == original)
            store.editAnnotation(a.id, text: "用户自己改的"); #expect(try userText() == original)
            store.revertRewrite(a.id); #expect(try userText() == original)
            store.dismissAnnotation(a.id); #expect(try userText() == original)
        }
        #expect(try store.vault.get(id: id)?.status == .ready)
        #expect(try store.vault.get(id: id)?.title == "被模型改写的标题")
    }

    @Test func rewriteDisplaysAndReverts() async throws {
        let store = try mkStore()
        let id = await store.submitText("明天3点开会", attachments: [])
        await store.waitForEnrichment()
        let rid = store.annotate(id, kind: .rewrite, text: "明天 15:00 开会", original: "明天3点开会")
        _ = await store.window(around: fixedNow, filter: .all)
        guard case .line(let l)? = store.entry(id) else { Issue.record("no line"); return }
        #expect(l.text == "明天 15:00 开会" && l.original == "明天3点开会")
        store.revertRewrite(rid)
        guard case .line(let l2)? = store.entry(id) else { Issue.record("no line"); return }
        #expect(l2.text == "明天3点开会" && l2.original == nil)
    }

    @Test func dateEntityAnnotation() async throws {
        let store = try mkStore()
        let id = await store.submitText("Dinner tomorrow at 7pm", attachments: [])
        await store.waitForEnrichment()
        let anns = try store.vault.annotations(forRefs: [id])[id] ?? []
        #expect(anns.contains { $0.kind == .entity })
    }

    @Test func longTextBecomesFile() async throws {
        let store = try mkStore()
        let id = await store.submitText(String(repeating: "字", count: 20_001), attachments: [])
        let m = try store.vault.get(id: id)
        #expect(m?.kind == .file)
        #expect(m?.assets.first?.mime == "text/plain")
    }

    @Test func attachmentsCapped() async throws {
        let store = try mkStore()
        let links = (0..<14).map { Attachment.link(URL(string: "https://example.com/\($0)")!) }
        _ = await store.submitText("", attachments: links)
        #expect(try store.vault.count() == NoteStore.maxAttachments)
    }
}

@Suite struct ProjectionRuleTests {
    func shot(_ id: String, _ min: Double, kind: MemoryItem.Kind = .screenshot) -> MemoryItem {
        MemoryItem(id: id, kind: kind, capturedAt: fixedNow.addingTimeInterval(-86_400 + min * 60), entry: .photoLibrary, title: id, status: .ready)
    }
    func project(_ mems: [MemoryItem], ageDays: Int = 1, ctx: ProjectionContext? = nil, approvals: [ApprovalRecord] = []) -> [StreamEntry] {
        var ins = DayInputs(); ins.memories = mems; ins.approvals = approvals
        let day = utc.startOfDay(for: fixedNow.addingTimeInterval(-Double(ageDays) * 86_400))
        var c = DayCounts(); c.shot = mems.count
        return StreamProjector.project(day: day, inputs: ins, counts: c, total: mems.count, ctx: ctx ?? ProjectionContext(calendar: utc, now: fixedNow))
    }

    @Test func stackNeedsThreeWithinTenMinutes() {
        let three = project([shot("a", 0), shot("b", 4), shot("c", 9)])
        #expect(three.contains { if case .cluster(let c) = $0 { return c.members.count == 3 }; return false })
        let two = project([shot("a", 0), shot("b", 4)])
        #expect(!two.contains { if case .cluster = $0 { return true }; return false })
        // 间隔 >10 分钟断开
        let gap = project([shot("a", 0), shot("b", 4), shot("c", 15), shot("d", 18)])
        #expect(!gap.contains { if case .cluster = $0 { return true }; return false })
        // 种类不同断开
        let mixed = project([shot("a", 0), shot("b", 2), MemoryItem(id: "v", kind: .voice, capturedAt: fixedNow.addingTimeInterval(-86_400 + 180), entry: .hiInput, title: "v", userText: "x", assets: [.init(role: .original, path: "a", mime: "a", bytes: 1)], status: .ready), shot("c", 4)])
        #expect(!mixed.contains { if case .cluster = $0 { return true }; return false })
        // 链式：每个间隔 ≤10 即使总跨度 >10
        let chain = project([shot("a", 0), shot("b", 9), shot("c", 18), shot("d", 27)])
        #expect(chain.contains { if case .cluster(let c) = $0 { return c.members.count == 4 }; return false })
    }

    @Test func aNoteTheAgentSavedShowsItsWords() {
        let m = MemoryItem(id: "mem_a", kind: .text, capturedAt: fixedNow.addingTimeInterval(-86_400 + 60), entry: .agent, title: "Weekly plan",
                           contentText: "The weekly plan is ready", sourceApp: "hi-agent", status: .ready)
        let out = project([m])
        #expect(out.contains { if case .line(let l) = $0 { return l.text == "The weekly plan is ready" }; return false }, "not an empty line")
    }

    @Test func pinnedAndFailedNeverStack() {
        var ctx = ProjectionContext(calendar: utc, now: fixedNow); ctx.pins = ["b"]
        let out = project([shot("a", 0), shot("b", 1), shot("c", 2)], ctx: ctx)
        #expect(!out.contains { if case .cluster = $0 { return true }; return false })
    }

    @Test func railShowsTimeOnlyForFirstInThirtyMinuteChain() {
        let m = (0..<4).map { MemoryItem(id: "t\($0)", kind: .text, capturedAt: fixedNow.addingTimeInterval(-86_400 + Double([0, 10, 25, 70][$0]) * 60), entry: .hiInput, title: "t", userText: "x\($0)", status: .ready) }
        let out = project(m)
        let shows: [Bool] = out.compactMap { if case .line(let l) = $0 { return l.showsTime }; return nil }
        #expect(shows == [true, false, false, true])
    }

    @Test func oldDaysFoldButKeepWaitingAndPinned() {
        let mems = (0..<6).map { MemoryItem(id: "m\($0)", kind: .text, capturedAt: fixedNow.addingTimeInterval(-5 * 86_400 + Double($0) * 3600), entry: .hiInput, title: "t", userText: "x", status: .ready) }
        let appr = ApprovalRecord(id: "appr_x", taskID: "t", summary: "s", state: .waiting, createdAt: fixedNow.addingTimeInterval(-5 * 86_400 + 100))
        var ctx = ProjectionContext(calendar: utc, now: fixedNow); ctx.pins = ["m2"]
        let out = project(mems, ageDays: 5, ctx: ctx, approvals: [appr])
        guard case .dayBreak(let d) = out[0] else { Issue.record("no break"); return }
        #expect(d.folded && d.count == 6)
        #expect(out.count == 3)    // 折线 + 钉住 + 待批
        #expect(out.contains { $0.id == "m2" } && out.contains { $0.id == "appr_x" })
        // 最近 3 天不折叠
        let recent = project(mems, ageDays: 2)
        if case .dayBreak(let r) = recent[0] { #expect(!r.folded) }
        #expect(recent.count == 7)
        // 手动展开
        ctx.expandedDays = [StreamProjector.dayID(utc.startOfDay(for: fixedNow.addingTimeInterval(-5 * 86_400)), utc)]
        let open = project(mems, ageDays: 5, ctx: ctx, approvals: [appr])
        if case .dayBreak(let r) = open[0] { #expect(!r.folded && r.expanded) }
        #expect(open.count == 8)
    }

    @Test func searchCollapsesNonMatches() {
        let mems = (0..<6).map { MemoryItem(id: "m\($0)", kind: .text, capturedAt: fixedNow.addingTimeInterval(-86_400 + Double($0) * 3600), entry: .hiInput, title: "t", userText: "x", status: .ready) }
        var ctx = ProjectionContext(calendar: utc, now: fixedNow); ctx.matches = ["m2", "m3"]
        let out = project(mems, ctx: ctx)
        let kinds = out.map { e -> String in switch e { case .dayBreak: "d"; case .hidden(let h): "h\(h.count)"; default: "e" } }
        #expect(kinds == ["d", "h2", "e", "e", "h2"])
    }
}

@Suite struct StoreBehaviourTests {
    @Test func everyStateFixtureProjects() async throws {
        let v = try Vault(directory: tmpDir())
        let ids = try StreamFixtureData.populateEveryState(v, now: fixedNow, calendar: utc)
        let store = try mkStore(v)
        let w = await store.window(around: fixedNow, filter: .all)
        var kinds = Set<SlipModel.Kind>()
        var stamps = Set<StampKind>()
        var sawCluster = false, sawSummary = false, sawFolded = false, sawLine = false
        for e in w.entries {
            switch e {
            case .slip(let s): kinds.insert(s.kind); if let st = s.stamp { stamps.insert(st) }
            case .cluster(let c): sawCluster = true; for m in c.members { kinds.insert(m.kind) }
            case .summary: sawSummary = true
            case .dayBreak(let d): if d.folded { sawFolded = true }
            case .line: sawLine = true
            default: break
            }
        }
        for k in SlipModel.Kind.allCases { #expect(kinds.contains(k), "missing kind \(k)") }
        for s in [StampKind.live, .retry, .dup, .failed, .local, .draft, .queued, .running, .done, .waiting, .allowed, .denied, .expired] { #expect(stamps.contains(s), "missing stamp \(s)") }
        #expect(sawCluster && sawSummary && sawFolded && sawLine)
        #expect(store.pendingCount == 3)      // 2 待批 + 1 QUEUED
        // 被删引用 → 已删除
        guard case .slip(let ask)? = store.entry(ids["ask_done"]!), case .ask(let p) = ask.payload else { Issue.record("no ask"); return }
        #expect(p.citations.contains { $0.deleted } && p.citations.contains { !$0.deleted })
        // 摘要 ≤200
        for e in w.entries { if case .slip(let s) = e { #expect((s.body ?? "").count <= 201) } }
        // 未读：result、待批、失败的 ask/任务
        guard case .slip(let r)? = store.entry(ids["result"]!) else { Issue.record("no result"); return }
        #expect(r.unread)
        store.markSeen(ids["result"]!)
        guard case .slip(let r2)? = store.entry(ids["result"]!) else { return }
        #expect(!r2.unread)
    }

    @Test func deleteUndoAndPin() async throws {
        let store = try mkStore()
        let id = await store.submitText("要删的一条", attachments: [])
        let keep = await store.submitText("留下的一条", attachments: [])
        _ = await store.window(around: fixedNow, filter: .all)
        store.delete(id)
        #expect(store.entries.contains { $0.id == "undo_" + id })
        #expect(!store.entries.contains { $0.id == id })
        #expect(try store.vault.get(id: id)?.deletedAt != nil)
        store.undoDelete(id)
        #expect(store.entries.contains { $0.id == id } && !store.entries.contains { $0.id == "undo_" + id })
        // 最多保留 3 个撤销行
        for _ in 0..<4 { let x = await store.submitText("x", attachments: []); store.delete(x) }
        #expect(store.entries.filter { if case .undo = $0 { return true }; return false }.count == 3)
        store.pin(keep, true)
        guard case .line(let l)? = store.entry(keep) else { Issue.record("no line"); return }
        #expect(l.pinned)
        // 7 天后物理删除
        #expect(try store.vault.purgeDeleted(now: fixedNow.addingTimeInterval(8 * 86_400)) >= 4)
    }

    @Test func pinnedAndWaitingSurviveFold() async throws {
        let v = try Vault(directory: tmpDir())
        _ = try StreamFixtureData.populateEveryState(v, now: fixedNow, calendar: utc)
        let store = try mkStore(v)
        let w = await store.window(around: fixedNow, filter: .all)
        let folded = w.entries.compactMap { e -> DayBreak? in if case .dayBreak(let d) = e, d.folded { return d }; return nil }
        #expect(folded.count >= 3)
        #expect(w.entries.contains { $0.id == "fx_pinnedOld" })     // 钉住的旧条留在折叠日下
        // 展开旧日
        let d = folded[0]
        store.setDay(d.date, expanded: true)
        #expect(store.entries.filter { if case .line = $0 { return true }; if case .slip = $0 { return true }; return false }.count > 10)
    }

    @Test func dayNoteGeneratedOnceAndSilent() async throws {
        let v = try Vault(directory: tmpDir())
        let store = try mkStore(v)
        for i in 0..<4 { try v.upsert(MemoryItem(id: "mem_y\(i)", kind: .text, capturedAt: fixedNow.addingTimeInterval(-86_400 + Double(i) * 600), entry: .hiInput, title: "t", userText: "y\(i)", status: .ready)) }
        try v.upsert(TaskRecord(title: "q", state: .queued, createdAt: fixedNow.addingTimeInterval(-86_400 + 7200)))
        _ = await store.window(around: fixedNow, filter: .all)
        let notes = try v.marks(.daynote)
        #expect(notes.count == 1)
        let counts: DayNoteCounts? = Vault.unjson(notes[0].payload)
        #expect(counts == DayNoteCounts(entries: 5, pending: 1, unfinishedTasks: 1))
        _ = await store.window(around: fixedNow, filter: .all)
        #expect(try v.marks(.daynote).count == 1)
        guard case .slip(let s)? = store.entries.last(where: { if case .slip(let s) = $0 { return s.kind == .dayNote }; return false }) else { Issue.record("no daynote"); return }
        #expect(!s.unread)
        // 今天 21:00 前不生成；<3 条不生成
        #expect(try v.mark(.daynote, key: StreamProjector.dayID(utc.startOfDay(for: fixedNow), utc)) == nil)
    }

    @Test func screenshotSummaryAndDup() async throws {
        let v = try Vault(directory: tmpDir())
        let store = try mkStore(v)
        _ = await store.window(around: fixedNow, filter: .all)      // 首次：水位线=现在
        for i in 0..<3 {
            try v.upsert(MemoryItem(id: "shot_\(i)", kind: .screenshot, capturedAt: fixedNow.addingTimeInterval(60 * Double(i + 1)), entry: .screenshotAutomation, title: "s", contentText: "ocr", status: .ready))
        }
        try v.upsert(MemoryItem(id: "shot_h", kind: .screenshot, capturedAt: fixedNow.addingTimeInterval(-60), entry: .screenshotAutomation, title: "s", status: .ready))
        let sha = String(repeating: "ab", count: 32)
        try v.upsert(MemoryItem(id: "shot_dupe", kind: .screenshot, capturedAt: fixedNow.addingTimeInterval(-3600), entry: .photoLibrary, title: "s", assets: [.init(role: .original, path: "p", mime: "m", bytes: 1, sha256: sha)], status: .ready))
        #expect(try v.memoryID(withSHA256: sha) == "shot_dupe")
        try v.noteScreenshotDuplicate(of: "shot_dupe")
        let store2 = try mkStore(v, now: fixedNow.addingTimeInterval(600))
        _ = await store2.window(around: fixedNow, filter: .all)
        guard case .summary(let s)? = store2.entries.last else { Issue.record("no summary"); return }
        #expect(s.count == 3 && s.duplicates == 1)
        #expect(!store2.entries.contains { $0.id == "shot_0" })      // 汇总行内，不单独出现
        store2.acknowledgeShotsSummary()
        #expect(store2.entries.contains { $0.id == "shot_0" || $0.id.hasPrefix("stack_") })
        #expect(!store2.entries.contains { if case .summary = $0 { return true }; return false })
    }

    @Test func askStreamPersistsAndFallsBack() async throws {
        let v = try Vault(directory: tmpDir())
        try v.upsert(MemoryItem(id: "mem_c1", kind: .text, capturedAt: fixedNow.addingTimeInterval(-3600), entry: .hiInput, title: "方案", userText: "老王说方案二更稳妥", status: .ready))
        let store = try mkStore(v)
        store.askProvider = { _, _ in AsyncStream { c in
            c.yield(.citations(["mem_c1"])); c.yield(.text("方案二")); c.yield(.text("更稳妥[1]"))
            c.yield(.privacy(used: 1, redacted: 2, blocked: 0, model: "m")); c.finish()
        } }
        var events: [AskEvent] = []
        for await e in store.ask("方案是什么", range: nil) { events.append(e) }
        #expect(events.count == 4)
        let a = try v.asks().first
        #expect(a?.state == .done && a?.answer == "方案二更稳妥[1]" && a?.redactedCount == 2 && a?.citationIDs == ["mem_c1"])
        // 离线 → 本机相关记忆
        store.askProvider = { _, _ in AsyncStream { c in c.yield(.failed(.offline)); c.finish() } }
        for await _ in store.ask("方案", range: nil) {}
        #expect(try v.asks().last?.state == .local)
        #expect(try v.asks().last?.citationIDs == ["mem_c1"])
        // 无模型
        store.askProvider = nil
        for await _ in store.ask("方案", range: nil) {}
        #expect(try v.asks().last?.state == .local)
        // 失败
        store.askProvider = { _, _ in AsyncStream { c in c.yield(.failed(.blocked)); c.finish() } }
        for await _ in store.ask("方案", range: nil) {}
        #expect(try v.asks().last?.state == .failed)
        // 重启后 streaming → failed
        try v.upsert(AskRecord(question: "q", state: .streaming))
        let n = try v.failInterruptedAsks()
        #expect(n == 1)
    }

    @Test func searchCoversAsksAnnotationsAndTranscripts() async throws {
        let v = try Vault(directory: tmpDir())
        try v.upsert(MemoryItem(id: "mem_v", kind: .voice, capturedAt: fixedNow.addingTimeInterval(-3600), entry: .hiInput, title: "语音", userText: "接客户前再对一遍报价", contentText: "接客户前再对一遍报价", status: .ready))
        try v.upsert(MemoryItem(id: "mem_s", kind: .screenshot, capturedAt: fixedNow.addingTimeInterval(-3000), entry: .photoLibrary, title: "截图", contentText: "订单号 8832-1190", status: .ready))
        try v.upsert(AskRecord(id: "ask_1", question: "上周的方案", answer: "倾向方案二", state: .done, createdAt: fixedNow.addingTimeInterval(-1000)))
        try v.upsert(AnnotationRecord(memoryID: "mem_v", entryRef: "mem_v", kind: .title, text: "客户报价复核"))
        try v.upsert(TaskRecord(id: "task_1", title: "整理周报", state: .running, createdAt: fixedNow.addingTimeInterval(-500)))
        let store = try mkStore(v)
        for (q, ref) in [("报价", "mem_v"), ("8832", "mem_s"), ("方案二", "ask_1"), ("复核", "mem_v"), ("周报", "task_1"), ("订单号", "mem_s")] {
            let refs = try v.searchRefs(q)
            #expect(refs.contains(ref), "query \(q) should hit \(ref), got \(refs)")
        }
        let w = await store.window(around: fixedNow, filter: StreamFilter(query: "方案二"))
        #expect(w.entries.contains { $0.id == "ask_1" })
        #expect(w.entries.contains { if case .hidden = $0 { return true }; return false } || w.entries.count >= 2)
    }

    @Test func approvalsExpireNeverAutoApprove() throws {
        let v = try Vault(directory: tmpDir())
        try v.upsert(ApprovalRecord(id: "appr_a", taskID: "t", summary: "s", state: .waiting, expiresAt: fixedNow.addingTimeInterval(-10), createdAt: fixedNow.addingTimeInterval(-86_400)))
        try v.upsert(ApprovalRecord(id: "appr_b", taskID: "t", summary: "s", state: .waiting, expiresAt: fixedNow.addingTimeInterval(1000), createdAt: fixedNow))
        #expect(try v.expireApprovals(now: fixedNow) == 1)
        #expect(try v.approval(id: "appr_a")?.state == .expired)
        #expect(try v.approval(id: "appr_b")?.state == .waiting)
    }

    @Test func unsavedSurvivesFailureAndRetry() async throws {
        let store = try mkStore()
        _ = await store.window(around: fixedNow, filter: .all)
        // 直接模拟：写入失败的条保留在 unsaved，不吞字。
        let item = MemoryItem(id: "mem_u", kind: .text, capturedAt: fixedNow, entry: .hiInput, title: "t", userText: "别丢")
        // 用 retrySave 对不存在的 id 是无操作，真实失败路径由 Vault 抛错触发；这里验证 notSaved 投影。
        var ins = DayInputs(); ins.memories = [item]
        var ctx = ProjectionContext(calendar: utc, now: fixedNow); ctx.unsaved = ["mem_u"]
        let out = StreamProjector.project(day: fixedNow, inputs: ins, counts: DayCounts(), total: 1, ctx: ctx)
        guard case .line(let l) = out[1] else { Issue.record("no line"); return }
        #expect(l.save == .notSaved && l.text == "别丢")
        #expect(store.retrySave("nope"))
    }
}

@Suite(.serialized) struct PerfTests {
    @Test func fiveThousandEntries() async throws {
        let v = try Vault(directory: tmpDir())
        let genMs = try await ms { _ = try StreamFixtureData.populate(v, count: 5000, days: 120, now: fixedNow, calendar: utc) }
        #expect(try v.count() == 5000 || (try v.count()) > 4900)
        perfLog("populate 5000 (batched txn): \(String(format: "%.0f", genMs)) ms")

        // 冷启动：新 NoteStore（含建索引）
        var cold: [Double] = []
        for _ in 0..<5 {
            let s = try mkStore(v)
            cold.append(await ms { _ = await s.window(around: fixedNow, filter: .all) })
        }
        let s = try mkStore(v)
        let first = await ms { _ = await s.window(around: fixedNow, filter: .all) }
        perfLog("window(around: today) cold start: first \(String(format: "%.1f", first)) ms, min/median/max of 5 fresh stores: \(String(format: "%.1f/%.1f/%.1f", cold.min()!, cold.sorted()[2], cold.max()!)) ms; rows=\(s.entries.count)")
        #expect(cold.sorted()[2] < 120)
        #expect(s.entries.count <= NoteStore.maxWindowRows + 50)

        // 日期跳转
        var jumps: [Double] = []
        for off in [10, 30, 60, 90, 110] {
            let d = utc.date(byAdding: .day, value: -off, to: fixedNow)!
            jumps.append(await ms { _ = await s.window(around: d, filter: .all) })
        }
        perfLog("window(around: jump to day -10/-30/-60/-90/-110): " + jumps.map { String(format: "%.1f", $0) }.joined(separator: " / ") + " ms")
        #expect(jumps.max()! < 250)

        // 分页
        _ = await s.window(around: fixedNow, filter: .all)
        let more = await ms { await s.loadEarlier() }
        perfLog("loadEarlier (one page): \(String(format: "%.1f", more)) ms; rows=\(s.entries.count)")
        #expect(s.entries.count <= NoteStore.maxWindowRows + 150)

        // FTS 首批
        var fts: [Double] = []
        for q in ["报价", "demo", "KV Cache", "订单号", "老王"] {
            fts.append(await ms { _ = try? v.searchRefs(q, limit: 60) })
        }
        perfLog("FTS first batch (60) for 报价/demo/KV Cache/订单号/老王: " + fts.map { String(format: "%.1f", $0) }.joined(separator: " / ") + " ms")
        #expect(fts.max()! < 150)
        let sw = await ms { _ = await s.window(around: fixedNow, filter: StreamFilter(query: "报价")) }
        perfLog("search window (query 报价, projected): \(String(format: "%.1f", sw)) ms")

        // submitText 在 5000 条库上
        _ = await s.window(around: fixedNow, filter: .all)
        var worst = 0.0
        for i in 0..<20 { worst = max(worst, await ms { _ = await s.submitText("新的一条 \(i)", attachments: []) }) }
        perfLog("submitText on 5000-entry vault, worst of 20: \(String(format: "%.2f", worst)) ms")
        #expect(worst < 50)
        await s.waitForEnrichment()

        // 引用跳转（目标不在窗口）
        let far = try v.memories(from: utc.date(byAdding: .day, value: -100, to: fixedNow)!, to: utc.date(byAdding: .day, value: -99, to: fixedNow)!).first!
        let lookup = await ms { _ = s.entry(far.id) }
        perfLog("entry(id) outside window (citation jump lookup): \(String(format: "%.1f", lookup)) ms")
    }
}
