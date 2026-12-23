import Foundation
import Testing
@testable import HiCore

// ANet Inbox contract 1.2 on the phone: sessions and their turns, the compact transcript (paging, cache, pruning, purge), the fetch
// rules (never a transcript in a background wake), resume and its refusals, and the answer scope `session`.

// MARK: Wire

@Suite struct InboxSessionWireTests {
    @Test func theContractInEffectIsTheLowerOfTheTwo() {
        #expect(InboxWire.effectiveContract("1.1") == "1.1" && InboxWire.effectiveContract("1.2") == "1.2" && InboxWire.effectiveContract("1.4") == "1.3")
        #expect(InboxWire.effectiveContract(nil) == nil)
        #expect(InboxWire.compare("1.10", "1.2") == 1 && InboxWire.compare("1.2", "1.2.0") == 0 && InboxWire.compare("1.1.9", "1.2") == -1)
        #expect(InboxWire.servesSessions(nil))                                                   // not reported yet: asked
        #expect(InboxWire.servesSessions(InboxInfo(aid: "a", name: "n", contract: "1.2")))
        #expect(InboxWire.servesSessions(InboxInfo(aid: "a", name: "n", contract: "2.0")))
        // Sessions are in effect from 1.2 only, whatever an older Inbox lists among its features.
        #expect(!InboxWire.servesSessions(InboxInfo(aid: "a", name: "n", contract: "1.1", features: ["pull", "session"])))
        #expect(!InboxWire.servesSessions(InboxInfo(aid: "a", name: "n", contract: "1.0")))
    }

    @Test func queriesCarryOnlyWhatTheirOperationTakes() throws {
        func obj(_ q: InboxQuery) throws -> [String: Any] { try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as? [String: Any]) }
        let s = try obj(.sessions())
        #expect(s["op"] as? String == "sessions" && s["state"] as? String == "recent" && s["limit"] as? Int == 50 && s.count == 3)
        let one = try obj(.session("s-abc", before: 7))
        #expect(one["id"] as? String == "s-abc" && one["before"] as? Int == 7 && one["limit"] as? Int == 20 && one["session"] == nil)
        let newest = try obj(.transcript("s-abc"))
        #expect(newest["session"] as? String == "s-abc" && newest["before"] == nil && newest["after"] == nil && newest["limit"] as? Int == 100)
        let both = try obj(.transcript("s-abc", before: 10, after: 20, limit: 500))     // never both bounds; at most 100
        #expect(both["after"] as? Int == 20 && both["before"] == nil && both["limit"] as? Int == 100)
        let e = try obj(.entry("s-abc", seq: 412))
        #expect(e["op"] as? String == "entry" && e["seq"] as? Int == 412 && e["session"] as? String == "s-abc")
    }

    @Test func answersAreReadLeniently() throws {
        let sessions = #"{"sessions":[{"id":"s-1","state":"working","label":"anet","last":{"tool":"Bash: go test ./...","at":5},"transcript":true,"resumable":false,"future":1},{"oops":true}],"more":false}"#
        let r = try JSONDecoder().decode(InboxSessionsReply.self, from: Data(sessions.utf8))
        #expect(r.sessions.map(\.id) == ["s-1"] && r.sessions[0].last?.tool == "Bash: go test ./..." && r.sessions[0].transcript == true)
        // `session`: wrapped or flat; steps as strings or objects.
        let wrapped = #"{"session":{"id":"s-1","state":"idle"},"turns":[{"task":"t-2","n":2,"steps":["Build",{"step":"Test","n":2,"of":3}]},{"bad":1}],"more":true}"#
        let w = try JSONDecoder().decode(InboxSessionReply.self, from: Data(wrapped.utf8))
        #expect(w.session.state == "idle" && w.turns.count == 1 && w.turns[0].steps == ["Build", "Test (2/3)"] && w.more)
        let flat = #"{"id":"s-1","state":"ended","turns":[{"task":"t-1","n":1,"result":"Done"}]}"#
        let f = try JSONDecoder().decode(InboxSessionReply.self, from: Data(flat.utf8))
        #expect(f.session.state == "ended" && f.turns.first?.result == "Done" && !f.more)
        // A transcript page: thinking (or any role the phone does not know) never appears; entries in seq order.
        let page = #"{"entries":[{"seq":12,"role":"agent","text":"b"},{"seq":11,"role":"thinking","text":"x"},{"seq":10,"role":"user","text":"a"}],"more":true}"#
        let p = try JSONDecoder().decode(InboxTranscriptPage.self, from: Data(page.utf8))
        #expect(p.entries.map(\.seq) == [10, 12] && p.first == 10 && p.last == 12 && p.more)
        // An entry as the Inbox answers it: flat (the entry's members, the parts, which part was cut); a wrapped one is read too.
        let flatEntry = #"{"seq":4,"at":9,"turn":2,"role":"tool","tool":{"id":"toolu_1","name":"Edit","label":"a.go","state":"done"},"input":"{\"a\":1}","input_cut":true,"diff":"+x","output":"ok","output_cut":true}"#
        let e2 = try #require(InboxEntryDetail.parse(Data(flatEntry.utf8), seq: 4))
        #expect(e2.tool?.name == "Edit" && e2.diff == "+x" && e2.output == "ok" && e2.cut == nil)
        #expect(e2.inputCut == true && e2.diffCut == nil && e2.outputCut == true && InboxEntryDetail.readable(e2.input ?? "") == "{\n  \"a\" : 1\n}")
        let e1 = try #require(InboxEntryDetail.parse(Data(#"{"entry":{"seq":3,"input":{"command":"ls"},"diff":"+a","tool":{"name":"Bash","state":"done"}}}"#.utf8), seq: 3))
        #expect(e1.input?.contains("\"command\" : \"ls\"") == true && e1.diff == "+a" && e1.tool?.name == "Bash" && e1.output == nil)
        // A resume's acknowledgement: `task` stays a state word; the new turn's id is `task_id`, absent when it did not start in time.
        let ack = try JSONDecoder().decode(InboxAck.self, from: Data(#"{"id":"m-1","state":"delivered","task":"accepted","task_id":"t-9","resumed":true}"#.utf8))
        #expect(ack.task == "accepted" && ack.resumed == true && ack.resumedTurn == "t-9")
        let late = try JSONDecoder().decode(InboxAck.self, from: Data(#"{"id":"m-1","state":"delivered","task":"accepted","resumed":true}"#.utf8))
        #expect(late.resumed == true && late.resumedTurn == nil)
        let sent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(InboxAck(id: "m", task: "accepted", resumed: true, taskID: "t-2"))) as? [String: Any])
        #expect(sent["task_id"] as? String == "t-2" && sent["taskID"] == nil)
        // A text that resumes carries the flag; any other text does not.
        let msg = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(InboxMessage(id: "m-1", kind: "text", at: 1, text: "go", replyTo: "t-1", resume: true))) as? [String: Any])
        #expect(msg["resume"] as? Bool == true && msg["reply_to"] as? String == "t-1")
        let plain = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(InboxMessage(id: "m-2", kind: "text", at: 1, text: "go"))) as? [String: Any])
        #expect(plain["resume"] == nil)
    }
}

// MARK: Mapping and layout (pure)

@Suite struct InboxSessionMappingTests {
    @Test func aSessionMovesWithTheMessagesOfItsTurns() {
        let started = InboxMessage(id: "m-1", kind: InboxKind.status, at: 100, replyTo: "t-1",
                                   task: InboxTaskObject(title: "Fix the panic", session: "s-1", turn: 1, prompt: "Fix the panic in the soak test", origin: "owner"),
                                   status: InboxStatus(state: "running", ev: "started"))
        var s = InboxMapping.session(InboxMapping.newSession("s-1", from: started), after: started, taskID: "t-1")
        #expect(s.state == "working" && s.task == "t-1" && s.turns == 1 && s.title == "Fix the panic" && s.last?.prompt == "Fix the panic in the soak test")
        s = InboxMapping.session(s, after: InboxMessage(id: "m-2", kind: InboxKind.status, at: 110, replyTo: "t-1", status: InboxStatus(state: "running", step: "Bash: go test ./...", ev: "step")), taskID: "t-1")
        #expect(s.last?.tool == "Bash: go test ./..." && s.state == "working")
        s = InboxMapping.session(s, after: InboxMessage(id: "a-1", kind: InboxKind.ask, at: 120, replyTo: "t-1"), taskID: "t-1")
        #expect(s.state == "waiting" && s.waiting == ["a-1"])
        s = InboxMapping.session(s, after: InboxMessage(id: "c-1", kind: InboxKind.close, at: 130, replyTo: "a-1"), taskID: "t-1")
        #expect(s.state == "working" && s.waiting == nil)
        s = InboxMapping.session(s, after: InboxMessage(id: "r-1", kind: InboxKind.result, at: 140, text: "Fixed.\n\nThe loop now holds the lock.", replyTo: "t-1"), taskID: "t-1")
        #expect(s.state == "idle" && s.last?.reply == "Fixed. The loop now holds the lock." && s.last?.tool == nil && s.updated == 140)
        // An ended session stays ended on a late result; a new turn (a resumed session) works again.
        s.state = "ended"
        s = InboxMapping.session(s, after: InboxMessage(id: "r-2", kind: InboxKind.result, at: 150, text: "Late", replyTo: "t-1"), taskID: "t-1")
        #expect(s.state == "ended")
        let next = InboxMessage(id: "m-3", kind: InboxKind.status, at: 160, replyTo: "t-2", task: InboxTaskObject(title: "Background task finished", session: "s-1", turn: 2, origin: "system"),
                                status: InboxStatus(state: "running", ev: "started"))
        s = InboxMapping.session(s, after: next, taskID: "t-2")
        #expect(s.state == "working" && s.task == "t-2" && s.turns == 2 && s.title == "Fix the panic" && s.last?.prompt == "Background task finished")
    }

    @Test func previewsAreOneLineAndCutAtACharacterBoundary() {
        let long = String(repeating: "缓存", count: 200)                 // 1200 bytes
        let p = InboxMapping.preview(long, bytes: 300) ?? ""
        #expect(p.hasSuffix("…") && p.utf8.count <= 300 && !p.contains("\u{FFFD}"))
        #expect(InboxMapping.preview("  a\n\n b  ") == "a b")
        #expect(InboxMapping.preview("   ") == nil)
    }

    @Test func subagentWorkFoldsUnderItsTaskAndThinkingNeverAppears() {
        func e(_ seq: Int64, _ role: String, turn: Int = 1, tool: String? = nil, sub: Bool = false) -> InboxTranscriptEntry {
            InboxTranscriptEntry(seq: seq, turn: turn, role: role, text: "\(seq)", tool: tool.map { InboxToolCall(name: $0, label: "x", state: "done") }, sub: sub ? true : nil)
        }
        let entries = [e(5, "agent", sub: true),                                                 // a subagent whose Task is on an older page
                       e(6, "user"), e(7, "thinking"), e(8, "tool", tool: "Task"), e(9, "agent", sub: true), e(10, "tool", tool: "Grep", sub: true),
                       e(11, "agent"), e(12, "event", turn: 2), e(13, "tool", turn: 2, tool: "Edit")]
        let rows = InboxTranscriptLayout.rows(entries.shuffled())
        #expect(rows.map(\.id) == ["sub-5", "turn-1-6", "e-6", "e-8", "e-11", "turn-2-12", "e-12", "e-13"])
        #expect(rows.first { $0.id == "e-8" }?.children.map(\.seq) == [9, 10])
        #expect(rows.first?.children.map(\.seq) == [5] && rows.first?.entry == nil)
        #expect(!rows.contains { $0.entry?.role == "thinking" })
    }

    @Test func turnStatesBecomeTaskStates() {
        #expect(InboxMapping.taskState(turn: "done", ended: 5) == .done)
        #expect(InboxMapping.taskState(turn: "failed", ended: 5) == .failed)
        #expect(InboxMapping.taskState(turn: "open", ended: nil) == .running)
        #expect(InboxMapping.taskState(turn: nil, ended: 9) == .done)
    }
}

// MARK: Scope `session`

@Suite struct InboxSessionScopeTests {
    static let medium = InboxAsk(type: "approval", risk: 1, category: "exec", expires: 2_000_000_000, options: ["Allow once", "Deny"], deny: 1, scopes: ["once", "session"])

    @Test func sessionIsAllowedForMediumRiskWhenOffered() {
        let ok = InboxPolicy.judge(Self.medium, InboxAnswer(choice: 0, scope: "session", via: "app"), now: 1_900_000_000)
        #expect((try? ok.get())?.scope == "session")
        var notOffered = Self.medium; notOffered.scopes = ["once", "task"]
        #expect(InboxPolicy.judge(notOffered, InboxAnswer(choice: 0, scope: "session", via: "app"), now: 1_900_000_000) == .failure(.init(InboxReason.scopeNotAllowed)))
        var high = Self.medium; high.risk = 2
        #expect(InboxPolicy.judge(high, InboxAnswer(choice: 0, scope: "session", hold: true, via: "app"), now: 1_900_000_000) == .failure(.init(InboxReason.scopeNotAllowed)))
        // A notification allows once only.
        #expect(InboxPolicy.judge(Self.medium, InboxAnswer(choice: 0, scope: "session", via: "notification"), now: 1_900_000_000) == .failure(.init(InboxReason.scopeNotAllowed)))
        #expect(InboxPolicy.actions(Self.medium, on: .app).scopes.contains("session"))
        #expect(!InboxPolicy.actions(Self.medium, on: .notification).scopes.contains("session"))
    }
}

// MARK: The client against a fake Inbox of 1.2

@MainActor @Suite(.serialized) struct InboxSessionClientTests {
    static func until() -> Int64 { Int64(Date().timeIntervalSince1970) + 600 }

    private func queries(_ rig: InboxRig, _ op: String) async -> [InboxQuery] { await rig.inbox.queries.filter { $0.op == op } }

    @Test func pairingSeedsTheRecentSessionsAsHistory() async throws {
        let rig = try InboxRig()
        // Before the phone joined: an ended session from yesterday and one that works now.
        await rig.inbox.advance(-26 * 3600)
        let old = await rig.inbox.startSession(prompt: "Write the release notes", label: "anet-card")
        await rig.inbox.finish(old.task, text: "The notes are in docs/releases/0.6.0.md.")
        await rig.inbox.endSession(old.session)
        await rig.inbox.advance(26 * 3600)
        let now = await rig.inbox.startSession(prompt: "Fix the panic in the soak test", label: "anet-card")
        let askID = await rig.inbox.ask(now.task, text: "Run go test -race ./...", ask: InboxSessionScopeTests.medium)
        try await rig.pair()
        #expect(await queries(rig, "sessions").first?.state == "recent")
        let key = InboxIDs.key(rig.inbox.aid)
        let list = rig.center.sessions()
        #expect(list.map(\.sid) == [now.session, old.session])                                  // the most recently updated first
        #expect(list[0].state == .waiting && list[1].state == .ended && list[1].info.last?.reply == "The notes are in docs/releases/0.6.0.md.")
        // The request came from `pending`, without the task object's session members: it joins its session through the turn that
        // `sessions` named.
        let req = try #require(rig.store.openRequests().first)
        #expect(req.message.task?.session == nil && req.taskRef == InboxRefs.task(key, now.task))
        #expect(list[0].info.waiting == [askID])
        // The open turn's task row (seeded from `tasks`) belongs to its session: lists show the session instead.
        #expect(rig.center.turnTaskRefs().contains(InboxRefs.task(key, now.task)))
        #expect(rig.center.session(forTask: InboxRefs.task(key, now.task))?.sid == now.session)
        #expect(rig.notices.posted.isEmpty)
    }

    @Test func scopeSessionIsOfferedForMediumRiskOnly() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let s = await rig.inbox.startSession(prompt: "Clean the build")
        var high = InboxSessionScopeTests.medium; high.risk = 2
        let a1 = await rig.inbox.ask(s.task, text: "Run make test", ask: InboxSessionScopeTests.medium)
        let a2 = await rig.inbox.ask(s.task, text: "Run rm -rf build", ask: high)
        await rig.sync()
        let reqs = rig.store.openRequests()
        #expect(reqs.first { $0.message.id == a1 }?.message.ask?.scopes?.contains("session") == true)
        #expect(reqs.first { $0.message.id == a2 }?.message.ask?.scopes?.contains("session") == false)
    }

    @Test func anInboxOf11IsNeverAskedForSessions() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(contract: "1.1")
        try await rig.pair()
        await rig.center.refreshSessions()
        #expect(await queries(rig, "sessions").isEmpty)
        #expect(rig.center.sessions().isEmpty)
    }

    @Test func turnsArriveWithTheSyncAndTheSessionFollows() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let s = await rig.inbox.startSession(prompt: "Fix the panic in the soak test", label: "anet-card")
        await rig.inbox.milestone(s.task, "Find the cause", n: 1, of: 2)
        _ = await rig.inbox.ask(s.task, text: "Run go test ./...", ask: InboxSessionScopeTests.medium)
        await rig.sync()
        let key = InboxIDs.key(rig.inbox.aid)
        let ref = InboxRefs.session(key, s.session)
        var rec = try #require(rig.center.session(ref))
        #expect(rec.state == .waiting && rec.info.title == "Fix the panic in the soak test" && rec.info.label == nil)   // label: from `sessions`
        let turn = try #require(rig.center.turns(ref).first)
        #expect(turn.id == InboxRefs.task(key, s.task) && turn.n == 1 && turn.info.prompt == "Fix the panic in the soak test" && turn.info.origin == "owner")
        // The request is answered, the turn ends: idle, with the reply's preview.
        let req = try #require(rig.store.openRequests().first)
        #expect(await rig.hub.resolve(req.id, .allow, scope: .session, channel: .inApp) == .applied(.allowed))
        #expect(await rig.inbox.answers.last?.scope == "session")
        await rig.inbox.finish(s.task, text: "Fixed: eviction now takes the write lock.")
        await rig.sync()
        rec = try #require(rig.center.session(ref))
        #expect(rec.state == .idle && rec.info.last?.reply == "Fixed: eviction now takes the write lock.")
        #expect(rig.hub.task(InboxRefs.task(key, s.task))?.state == .done)
        // The list refresh brings what only the Inbox knows (the directory label).
        await rig.center.refreshSessions()
        #expect(rig.center.session(ref)?.info.label == "anet-card")
    }

    @Test func aSessionOpensWithItsNewestTurnsAndOlderOnRequest() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let s = await rig.inbox.startSession(prompt: "Turn 1")
        await rig.inbox.finish(s.task, text: "Result 1")
        for i in 2...25 {
            let t = await rig.inbox.startTurn(s.session, prompt: "Turn \(i)", origin: i == 3 ? "system" : "owner", title: i == 3 ? "Background task finished" : nil)
            await rig.inbox.finish(t, text: "Result \(i)")
        }
        await rig.center.refreshSessions()
        let ref = InboxRefs.session(InboxIDs.key(rig.inbox.aid), s.session)
        #expect(await rig.center.openSession(ref) == .fetched)
        var turns = rig.center.turns(ref)
        #expect(turns.map(\.n) == Array(6...25) && rig.center.session(ref)?.moreTurns == true)
        #expect(turns.last?.info.result == "Result 25" && turns.last?.info.prompt == "Turn 25")
        #expect(await rig.center.openSession(ref, older: true) == .fetched)
        #expect(await queries(rig, "session").last?.before == 6)
        turns = rig.center.turns(ref)
        #expect(turns.map(\.n) == Array(1...25) && rig.center.session(ref)?.moreTurns == false)
        let system = try #require(turns.first { $0.n == 3 })
        #expect(system.isSystem && system.info.prompt == nil && system.info.title == "Background task finished")
        #expect(await rig.center.openSession(ref, older: true) == .skipped)                     // nothing older
    }

    /// A session with `n` transcript entries (the prompt and `n - 1` of Claude's texts).
    private func longSession(_ rig: InboxRig, entries n: Int) async -> (String, String) {
        let s = await rig.inbox.startSession(prompt: "Read every file")
        for i in 2...n { await rig.inbox.agentText(s.session, "Text \(i)") }
        return (s.session, InboxRefs.session(InboxIDs.key(rig.inbox.aid), s.session))
    }

    @Test func theTranscriptPagesNewestFirstOlderOnScrollNewerAfterLast() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let (sid, ref) = await longSession(rig, entries: 230)
        await rig.center.refreshSessions()
        #expect(rig.center.session(ref)?.transcriptAllowed == true)
        #expect(await rig.center.fetchTranscript(ref, .newest) == .fetched)
        var st = try #require(rig.center.transcriptState(ref))
        #expect(rig.center.transcript(ref).count == 100 && st.first == 131 && st.last == 230 && st.moreOlder)
        #expect(await rig.center.fetchTranscript(ref, .older) == .fetched)
        #expect(await queries(rig, "transcript").last?.before == 131)
        #expect(await rig.center.fetchTranscript(ref, .older) == .fetched)
        st = try #require(rig.center.transcriptState(ref))
        #expect(rig.center.transcript(ref).map(\.seq) == Array(1...230) && st.first == 1 && !st.moreOlder)
        #expect(await rig.center.fetchTranscript(ref, .older) == .skipped)                     // nothing older: no call
        await rig.inbox.agentText(sid, "Text 231")
        #expect(await rig.center.fetchTranscript(ref, .newer) == .fetched)
        let q = try #require(await queries(rig, "transcript").last)
        #expect(q.after == 230 && q.before == nil)
        #expect(rig.center.transcript(ref).last?.text == "Text 231" && rig.center.transcriptState(ref)?.last == 231)
        // Opening again with the cache overlapping the newest page keeps the older pages.
        #expect(await rig.center.fetchTranscript(ref, .newest) == .fetched)
        #expect(rig.center.transcript(ref).count == 231 && rig.center.transcriptState(ref)?.first == 1)
    }

    @Test func aToolEntryIsFetchedWhenOpenedAndOutputOnlyWhenShared() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let s = await rig.inbox.startSession(prompt: "Edit the test")
        let seq = await rig.inbox.toolCall(s.session, name: "Edit", label: "cache_test.go", input: #"{"file_path":"cache_test.go"}"#, diff: "+func TestRace", output: "ok")
        await rig.inbox.toolDone(s.session, seq)
        await rig.center.refreshSessions()
        let ref = InboxRefs.session(InboxIDs.key(rig.inbox.aid), s.session)
        await rig.center.fetchTranscript(ref, .newest)
        let (d, o) = await rig.center.entry(ref, seq: seq)
        #expect(o == .fetched && d?.diff == "+func TestRace" && d?.output == nil && d?.outputCut == nil && d?.tool?.name == "Edit")
        // Cached: a second opening makes no call.
        let before = await queries(rig, "entry").count
        _ = await rig.center.entry(ref, seq: seq)
        #expect(await queries(rig, "entry").count == before)
        #expect(rig.center.transcript(ref).first { $0.seq == seq }?.tool?.state == "done")
    }

    @Test func longPartsArriveCutAndSaySo() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true, toolOutput: true, entryPartLimit: 64)
        try await rig.pair()
        let s = await rig.inbox.startSession(prompt: "Run the suite")
        let seq = await rig.inbox.toolCall(s.session, name: "Bash", label: "go test ./...", input: #"{"command":"go test ./..."}"#, output: String(repeating: "ok  \n", count: 100))
        await rig.inbox.toolDone(s.session, seq)
        await rig.center.refreshSessions()
        let ref = InboxRefs.session(InboxIDs.key(rig.inbox.aid), s.session)
        await rig.center.fetchTranscript(ref, .newest)
        let (d, o) = await rig.center.entry(ref, seq: seq)
        #expect(o == .fetched && d?.output?.utf8.count == 64 && d?.outputCut == true && d?.inputCut == nil && d?.input == #"{"command":"go test ./..."}"#)
        #expect(await rig.center.entry(ref, seq: 9999).1 == .refused(InboxReason.unknown))         // no such entry
    }

    @Test func sessionsOffPurgesTheCacheAndBadOpKeepsIt() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true, resume: true)
        try await rig.pair()
        let (_, ref) = await longSession(rig, entries: 6)
        await rig.center.refreshSessions()
        await rig.center.fetchTranscript(ref, .newest)
        #expect(rig.store.cachedTranscriptCount() == 6)
        // The Inbox's contract drops below 1.2 (an older Inbox installed): the phone still holds 1.2, the Inbox refuses, nothing goes.
        await rig.inbox.set(contract: "1.1")
        #expect(await rig.center.fetchTranscript(ref, .newest) == .refused(InboxReason.badOp))
        #expect(rig.store.cachedTranscriptCount() == 6)
        await rig.inbox.set(contract: "1.2", sessions: false)                                    // the owner turned `sessions` off for this phone
        #expect(await rig.client.refreshSessions() == .refused(InboxReason.sessionsOff))
        #expect(rig.store.cachedTranscriptCount() == 0 && rig.center.session(ref)?.transcriptAllowed == false && rig.center.session(ref)?.resumable == false)
        #expect(await rig.center.openSession(ref) == .refused(InboxReason.sessionsOff))
        #expect(!rig.center.sessions().isEmpty)                                                  // what the messages built stays
    }

    @Test func transcriptOffPurgesTheCacheOfThatInbox() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let (_, ref) = await longSession(rig, entries: 30)
        let s2 = await rig.inbox.startSession(prompt: "Second")
        let ref2 = InboxRefs.session(InboxIDs.key(rig.inbox.aid), s2.session)
        await rig.center.refreshSessions()
        await rig.center.fetchTranscript(ref, .newest)
        await rig.center.fetchTranscript(ref2, .newest)
        #expect(rig.store.cachedTranscriptCount() == 31)
        await rig.inbox.set(transcripts: false)                                                  // the owner turned it off on the computer
        #expect(await rig.center.fetchTranscript(ref, .newest) == .refused(InboxReason.transcriptOff))
        #expect(rig.store.cachedTranscriptCount() == 0 && rig.center.transcriptState(ref) == nil && rig.center.transcriptState(ref2) == nil)
        #expect(rig.center.session(ref)?.transcriptAllowed == false && rig.center.session(ref2)?.transcriptAllowed == false)
    }

    @Test func transcriptGoneKeepsWhatWasFetchedAndSaysSo() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let (sid, ref) = await longSession(rig, entries: 12)
        await rig.center.refreshSessions()
        await rig.center.fetchTranscript(ref, .newest)
        await rig.inbox.setTranscriptGone(sid)
        #expect(await rig.center.fetchTranscript(ref, .newest) == .refused(InboxReason.transcriptGone))
        #expect(rig.center.transcript(ref).count == 12 && rig.center.transcriptState(ref)?.gone == true)
    }

    @Test func aFailedFetchShowsTheCacheAsOfItsTimeAndTheComputerAsUnreachable() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let (_, ref) = await longSession(rig, entries: 5)
        await rig.center.refreshSessions()
        await rig.center.fetchTranscript(ref, .newest)
        let fetched = try #require(rig.center.transcriptState(ref)?.fetchedAt)
        #expect(rig.center.unreachableSince(rig.inbox.aid) == nil)
        await rig.inbox.drop(next: 1)
        #expect(await rig.center.fetchTranscript(ref, .newest) == .unavailable)
        #expect(rig.center.transcript(ref).count == 5 && rig.center.transcriptState(ref)?.fetchedAt == fetched)
        #expect(rig.center.unreachableSince(rig.inbox.aid) != nil)
        await rig.sync()                                                                         // the next contact clears it
        #expect(rig.center.unreachableSince(rig.inbox.aid) == nil)
    }

    @Test func theCacheIsPrunedAfter30DaysByFetchTime() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let (_, ref) = await longSession(rig, entries: 8)
        await rig.center.refreshSessions()
        await rig.center.fetchTranscript(ref, .newest)
        let s = await rig.inbox.startSession(prompt: "Edit")
        let seq = await rig.inbox.toolCall(s.session, name: "Edit", label: "a.go", diff: "+x")
        await rig.inbox.toolDone(s.session, seq)
        await rig.center.refreshSessions()
        let ref2 = InboxRefs.session(InboxIDs.key(rig.inbox.aid), s.session)
        await rig.center.fetchTranscript(ref2, .newest)
        _ = await rig.center.entry(ref2, seq: seq)
        #expect(rig.store.cachedTranscriptCount() == 8 + 2 + 1)
        rig.store.prune(now: Date().addingTimeInterval(29 * 86_400))
        #expect(rig.store.cachedTranscriptCount() == 11 && !rig.center.sessions().isEmpty)
        rig.store.prune(now: Date().addingTimeInterval(31 * 86_400))
        #expect(rig.store.cachedTranscriptCount() == 0 && rig.center.transcriptState(ref) == nil)
        #expect(rig.store.sessions().isEmpty && rig.store.turnTaskRefs().isEmpty)                // sessions and turns last changed before then go too
    }

    // MARK: Fetch rules

    @Test func noTranscriptIsFetchedInABackgroundWake() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let (sid, ref) = await longSession(rig, entries: 10)
        await rig.center.refreshSessions()
        #expect(await rig.client.transcript(ref, .newest, background: true) == .skipped)         // refused before any call
        #expect(await rig.client.entry(ref, seq: 1, background: true).1 == .skipped)
        #expect(await queries(rig, "transcript").isEmpty)
        #expect(await queries(rig, "entry").isEmpty)
        await rig.center.fetchTranscript(ref, .newest)                                           // the owner opened the conversation
        await rig.center.watch(ref)
        await rig.inbox.agentText(sid, "More")
        // A background wake (a push, a refresh) syncs messages only.
        let n = await queries(rig, "transcript").count
        _ = await rig.client.sync(deadline: Date().addingTimeInterval(25), background: true)
        #expect(await queries(rig, "transcript").count == n)
        // The foreground tick polls `after=last` while the session works.
        _ = await rig.client.sync(deadline: Date().addingTimeInterval(12), background: false)
        let q = try #require(await queries(rig, "transcript").last)
        #expect(await queries(rig, "transcript").count == n + 1 && q.after == 10)
        #expect(rig.center.transcript(ref).last?.text == "More")
    }

    @Test func theTickPollsOnlyTheConversationOnScreenWhileItWorks() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let s = await rig.inbox.startSession(prompt: "Fix it")
        await rig.center.refreshSessions()
        let ref = InboxRefs.session(InboxIDs.key(rig.inbox.aid), s.session)
        await rig.center.fetchTranscript(ref, .newest)
        func polls() async -> Int { await queries(rig, "transcript").count }
        let start = await polls()
        _ = await rig.client.sync(deadline: Date().addingTimeInterval(12), background: false)    // nothing on screen
        #expect(await polls() == start)
        await rig.center.watch(ref)
        _ = await rig.client.sync(deadline: Date().addingTimeInterval(12), background: false)
        #expect(await polls() == start + 1)
        await rig.inbox.finish(s.task, text: "Done.")                                             // the turn ends: one more page for the last reply
        _ = await rig.client.sync(deadline: Date().addingTimeInterval(12), background: false)
        #expect(await polls() == start + 2 && rig.center.transcript(ref).last?.text == "Done.")
        _ = await rig.client.sync(deadline: Date().addingTimeInterval(12), background: false)    // idle: no more polls
        #expect(await polls() == start + 2)
        await rig.center.watch(nil)
        #expect(await rig.client.watchedSession == nil)
    }

    // MARK: Resume

    private func endedSession(_ rig: InboxRig) async throws -> (sid: String, ref: String, latest: String) {
        let s = await rig.inbox.startSession(prompt: "Write the release notes")
        await rig.inbox.finish(s.task, text: "Written.")
        await rig.inbox.endSession(s.session)
        await rig.sync()
        await rig.center.refreshSessions()
        let key = InboxIDs.key(rig.inbox.aid)
        return (s.session, InboxRefs.session(key, s.session), InboxRefs.task(key, s.task))
    }

    @Test func resumeIsRefusedWhileTheSwitchIsOffOrTheSessionIsHeld() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let e = try await endedSession(rig)
        #expect(rig.center.session(e.ref)?.resumable == false)
        #expect(await rig.center.say(e.latest, "Add the known issues", resume: true) == .refused(InboxReason.resumeOff))
        #expect(await rig.inbox.texts.last?.resume == true)
        #expect(!rig.center.conversation(e.latest).contains { $0.kind == .owner })               // nothing shown as sent
        await rig.inbox.set(resume: true)
        await rig.inbox.setBusy(e.sid, true)
        #expect(await rig.center.say(e.latest, "Add the known issues", resume: true) == .refused(InboxReason.sessionBusy))
        await rig.inbox.setBusy(e.sid, false)
        await rig.inbox.set(agentStarts: false)
        #expect(await rig.center.say(e.latest, "Add the known issues", resume: true) == .refused(InboxReason.noAgent))
        await rig.inbox.set(sessions: false)
        #expect(await rig.center.say(e.latest, "Add the known issues", resume: true) == .refused(InboxReason.sessionsOff))
        await rig.inbox.drop(next: 1)
        #expect(await rig.center.say(e.latest, "Add the known issues", resume: true) == .unavailable)
        #expect(rig.center.session(e.ref)?.state == .ended && rig.center.turns(e.ref).count == 1)
        #expect(!rig.center.conversation(e.latest).contains { $0.kind == .owner })
    }

    @Test func aResumeWhoseTurnStartsLateWorksAgainAndTheSyncBringsTheTurn() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(resume: true, resumeIDInTime: false)
        try await rig.pair()
        let e = try await endedSession(rig)
        #expect(await rig.center.say(e.latest, "Add the known issues", resume: true) == .resumed(nil))
        #expect(rig.center.session(e.ref)?.state == .working && rig.center.turns(e.ref).count == 1)
        await rig.sync()                                                                         // the new turn's `started` carries its session
        let turns = rig.center.turns(e.ref)
        #expect(turns.map(\.n) == [1, 2] && turns.last?.info.prompt == "Add the known issues")
        #expect(rig.center.session(e.ref)?.info.task == turns.last.map { String($0.id.dropFirst(InboxRefs.taskPrefix(InboxIDs.key(rig.inbox.aid)).count)) })
    }

    @Test func aResumedSessionWorksAgainWithTheTextAsItsNewTurn() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(resume: true)
        try await rig.pair()
        let e = try await endedSession(rig)
        #expect(rig.center.session(e.ref)?.resumable == true)
        let out = await rig.center.say(e.latest, "Add the known issues", resume: true)
        guard case .resumed(let turn?) = out else { Issue.record("not resumed: \(out)"); return }
        let rec = try #require(rig.center.session(e.ref))
        #expect(rec.state == .working && !rec.resumable && rec.info.task == turn)
        let newest = try #require(rig.center.turns(e.ref).last)
        #expect(newest.n == 2 && newest.info.prompt == "Add the known issues" && newest.info.origin == "owner")
        await rig.sync()                                                                         // the new turn's own messages agree
        #expect(rig.center.turns(e.ref).map(\.n) == [1, 2] && rig.center.session(e.ref)?.state == .working)
    }

    @Test func aTextToARunningTurnIsDeliveredWhateverTheFlag() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let s = await rig.inbox.startSession(prompt: "Fix it")
        await rig.sync()
        let latest = InboxRefs.task(InboxIDs.key(rig.inbox.aid), s.task)
        #expect(await rig.center.say(latest, "Also update the notes", resume: true) == .input)
        #expect(await rig.inbox.inputs(s.task) == ["Also update the notes"])
        #expect(rig.center.conversation(latest).last?.text == "Also update the notes")
    }

    @Test func anUnknownSessionIsRefusedAndForgottenHere() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let (_, ref) = await longSession(rig, entries: 3)
        await rig.center.refreshSessions()
        await rig.center.fetchTranscript(ref, .newest)
        // The phone holds a session the Inbox does not know (its data was reset).
        var ghost = try #require(rig.center.session(ref))
        ghost.id = InboxRefs.session(InboxIDs.key(rig.inbox.aid), "s-gone"); ghost.info.id = "s-gone"
        try rig.store.put(ghost)
        #expect(await rig.center.openSession(ghost.id) == .refused(InboxReason.unknownSession))
        #expect(await rig.center.fetchTranscript(ghost.id, .newest) == .refused(InboxReason.unknownSession))
        #expect(rig.center.session(ghost.id)?.transcriptAllowed == false)
        #expect(rig.center.transcript(ref).count == 3)                                            // the other session keeps its cache
    }

    @Test func removingTheInboxForgetsItsSessionsAndTranscripts() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)
        try await rig.pair()
        let (_, ref) = await longSession(rig, entries: 4)
        await rig.center.refreshSessions()
        await rig.center.fetchTranscript(ref, .newest)
        await rig.center.remove(rig.inbox.aid)
        #expect(rig.store.sessions().isEmpty && rig.store.turnTaskRefs().isEmpty && rig.store.cachedTranscriptCount() == 0)
        #expect(rig.store.transcriptState(session: ref) == nil)
    }
}
