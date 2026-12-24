import Foundation
import Testing
@testable import HiCore

// ANet Inbox contract 1.3 on the phone: the wire (cursors, waiting reads, presence, subtasks, projects, starting work, devices), the
// reset rule of the cached transcript, the limits of waiting reads, presence, and the outcomes of a start, against a fake Inbox of 1.3.

private func json(_ q: InboxQuery) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as? [String: Any])
}

/// Waits until `cond` holds (the live loop runs in its own task), at most `timeout` seconds.
@MainActor
private func eventually(_ timeout: Double = 3, _ cond: () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if await cond() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await cond()
}

// MARK: Wire (pure)

@Suite struct InboxLiveWireTests {
    @Test func aCursorTravelsAsSinceAndTheWaitIsBounded() throws {
        let c = InboxCursor(epoch: "ejkrymsyz", rev: 65)
        let t = try json(.transcript("s-k3m7q2xw7d4ha5ze", since: c, wait: 30))
        let since = try #require(t["since"] as? [String: Any])
        #expect(since["epoch"] as? String == "ejkrymsyz" && since["rev"] as? Int == 65)
        #expect(t["wait_s"] as? Int == 15 && t["before"] == nil && t["after"] == nil && t["limit"] as? Int == 100)
        let s = try json(.session("s-1", since: c, wait: 15))
        #expect(s["id"] as? String == "s-1" && (s["since"] as? [String: Any])?["rev"] as? Int == 65 && s["wait_s"] as? Int == 15)
        // Without a cursor the list query is that of 1.2: no `since`, no wait.
        let plain = try json(.sessions(since: nil, wait: 15))
        #expect(plain["since"] == nil && plain["wait_s"] == nil && plain["state"] as? String == "recent")
        let roots = try json(.sessions(since: c, wait: 0, roots: true))
        #expect(roots["roots"] as? Bool == true && roots["wait_s"] == nil && roots["since"] is [String: Any])
        // `since` stays a number in the other queries; both forms read back.
        let sync = try json(.sync(since: 42))
        #expect(sync["since"] as? Int == 42)
        let back = try JSONDecoder().decode(InboxQuery.self, from: JSONEncoder().encode(InboxQuery.transcript("s-1", since: c, wait: 5)))
        #expect(back.cursor == c && back.since == nil && back.waitS == 5)
        let n = try JSONDecoder().decode(InboxQuery.self, from: Data(#"{"op":"sync","since":7}"#.utf8))
        #expect(n.since == 7 && n.cursor == nil)
    }

    @Test func presenceProjectsAndDevicesCarryOnlyTheirMembers() throws {
        let p = try json(.presence(visible: true, focus: "", at: 1_796_800_000))
        #expect(p["op"] as? String == "presence" && p["visible"] as? Bool == true && p["focus"] as? String == "" && p["at"] as? Int == 1_796_800_000)
        #expect(p.count == 4)
        let pj = try json(.projects), dv = try json(.devices)
        #expect(pj.count == 1 && pj["op"] as? String == "projects")
        #expect(dv.count == 1 && dv["op"] as? String == "devices")
    }

    @Test func answersOf13AreReadLeniently() throws {
        let sessions = #"{"sessions":[{"id":"s-1","state":"working","rev":12,"parent":"s-0","ref":"baf/s-1","children":{"working":1,"waiting":"x","done":3,"failed":0,"asks":["a-1"]}},{"id":"s-0","state":"idle"}],"more":false,"epoch":"elist0001","rev":40}"#
        let r = try JSONDecoder().decode(InboxSessionsReply.self, from: Data(sessions.utf8))
        #expect(r.cursor == InboxCursor(epoch: "elist0001", rev: 40))
        let s = r.sessions[0]
        #expect(s.rev == 12 && s.parent == "s-0" && s.ref == "baf/s-1" && s.isSubtask && !r.sessions[1].isSubtask)
        #expect(s.children == InboxChildren(working: 1, waiting: 0, done: 3, failed: 0, asks: ["a-1"]) && s.children?.total == 4 && s.children?.open == 1)
        let page = #"{"entries":[{"seq":9,"role":"agent","text":"b"}],"first":9,"last":9,"more":true,"epoch":"eaaaaaaaa","rev":70,"removed":[4,2],"reset":false}"#
        let t = try JSONDecoder().decode(InboxTranscriptPage.self, from: Data(page.utf8))
        #expect(t.cursor == InboxCursor(epoch: "eaaaaaaaa", rev: 70) && t.removed == [4, 2] && !t.reset && t.more)
        let old = try JSONDecoder().decode(InboxTranscriptPage.self, from: Data(#"{"entries":[],"more":false}"#.utf8))
        #expect(old.cursor == nil && old.removed.isEmpty && !old.reset)
        let one = try JSONDecoder().decode(InboxSessionReply.self, from: Data(#"{"session":{"id":"s-1","state":"idle"},"turns":[],"more":false,"epoch":"eaaaaaaaa","rev":3}"#.utf8))
        #expect(one.cursor == InboxCursor(epoch: "eaaaaaaaa", rev: 3))
        #expect(InboxCursor.from(epoch: "", rev: 3) == nil && InboxCursor.from(epoch: "e1", rev: nil) == nil)
        let projects = #"{"projects":[{"id":"tasks","name":"ANet Tasks","tasks":true},{"id":"p-web","name":"web","opened":1796800000},{"name":"no id"}],"roles":[{"id":"writer","name":"Writer"}],"app":"anet-one"}"#
        let pr = try JSONDecoder().decode(InboxProjectsReply.self, from: Data(projects.utf8))
        #expect(pr.projects.map(\.id) == ["tasks", "p-web"] && pr.projects[0].tasks && pr.projects[1].openedAt != nil && pr.roles.map(\.id) == ["writer"] && pr.app == "anet-one")
        let devices = #"{"devices":[{"aid":"b1","kind":"card","name":"ANet Card 7F3A","last_seen":5},{"kind":"phone"},{"aid":"b2","kind":"phone","name":"iPad"}]}"#
        let dr = try JSONDecoder().decode(InboxDevicesReply.self, from: Data(devices.utf8))
        #expect(dr.devices.map(\.aid) == ["b1", "b2"] && dr.devices[0].isCard && dr.devices[0].lastSeenAt != nil && dr.devices[1].lastSeen == 0)
        #expect(dr.devices.allSatisfy { $0.isListedDevice })
    }

    @Test func theTaskObjectCarriesSubtaskAndStartFields() throws {
        let m = InboxMessage(id: "m-1", kind: InboxKind.task, at: 1, text: "Fix the link", task: InboxTaskObject(op: "new", project: "p-web", role: "writer"))
        let o = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as? [String: Any])
        let task = try #require(o["task"] as? [String: Any])
        #expect(task["op"] as? String == "new" && task["project"] as? String == "p-web" && task["role"] as? String == "writer" && task.count == 3)
        let ask = #"{"id":"a-1","kind":"ask","at":1,"reply_to":"t-2","task":{"title":"Check the figures","parent":"t-1","ref":"baf/s-2","parent_title":"Quarterly report"}}"#
        let a = try JSONDecoder().decode(InboxMessage.self, from: Data(ask.utf8))
        #expect(a.task?.parentTitle == "Quarterly report" && a.task?.parent == "t-1" && a.task?.ref == "baf/s-2" && a.task?.isSubtask == true)
        let back = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as? [String: Any])
        #expect((back["task"] as? [String: Any])?["parent_title"] as? String == "Quarterly report")
    }

    @Test func featuresOf13AreInEffectOnlyWhenBothSidesDeclareThem() {
        let inbox = InboxInfo(aid: "a", name: "n", version: "0.4.0", contract: "1.3", features: InboxWire.phoneFeatures + ["delegate"])
        let now = InboxWire.featuresInEffect(inbox, declared: InboxWire.declaration)
        #expect(now.isSuperset(of: InboxWire.features13) && now.contains("session") && !now.contains("delegate"))
        // Paired before 1.3 (nothing recorded): the Inbox still has the declaration of 1.2.
        let before = InboxWire.featuresInEffect(inbox, declared: nil)
        #expect(before.isDisjoint(with: InboxWire.features13) && before.contains("transcript"))
        #expect(InboxWire.featuresInEffect(inbox, declared: "refused " + InboxWire.declaration).isDisjoint(with: InboxWire.features13))
        // An Inbox of 1.2 that lists a feature of 1.3 does not serve it.
        let old = InboxInfo(aid: "a", name: "n", contract: "1.2", features: InboxWire.phoneFeatures)
        #expect(InboxWire.featuresInEffect(old, declared: InboxWire.declaration).isDisjoint(with: InboxWire.features13))
        #expect(InboxWire.featuresInEffect(nil, declared: InboxWire.declaration).isEmpty)
        #expect(InboxWire.declaration.hasPrefix("1.3 ") && InboxWire.declaration.contains("live"))
    }

    @Test func refusalsOfAStartReadInTheOwnersTerms() {
        #expect(InboxStartRefusal(code: "unknown_project") == .unknownProject)
        #expect(InboxStartRefusal(code: "unknown_role") == .unknownRole)
        #expect(InboxStartRefusal(code: "not_owner") == .notOwner)
        #expect(InboxStartRefusal(code: "not_supported") == .notSupported && InboxStartRefusal(code: "bad_op") == .notSupported)
        #expect(InboxStartRefusal(code: "text_required") == .emptyText)
        #expect(InboxStartRefusal(code: "duplicate") == .other("duplicate") && InboxStartRefusal(code: "duplicate").copyKey == "newTask.refused.other")
        #expect(InboxStartRefusal.unknownProject.copyKey == "newTask.refused.unknownProject")
    }
}

// MARK: Waiting-read limits and presence (pure)

@Suite struct InboxLiveLimitTests {
    static let t0 = Date(timeIntervalSince1970: 1_796_800_000)

    @Test func oneWaitingReadPerSession() {
        var s = InboxLiveSlots()
        let a = s.acquire(inbox: "i1", session: "s-1", now: Self.t0)
        #expect(a != nil && s.running(inbox: "i1", session: "s-1"))
        let again = s.acquire(inbox: "i1", session: "s-1", now: Self.t0)
        #expect(again == nil)                                                                 // the first still runs
        let other = s.acquire(inbox: "i2", session: "s-1", now: Self.t0)
        #expect(other != nil)                                                                 // the same key on another Inbox is another session
        s.release(a!, abandoned: false, startedAt: Self.t0, now: Self.t0.addingTimeInterval(3))
        #expect(!s.running(inbox: "i1", session: "s-1"))
        let after = s.acquire(inbox: "i1", session: "s-1", now: Self.t0)
        #expect(after != nil)
    }

    @Test func fourWaitingReadsPerInboxOneOfThemTheLists() {
        var s = InboxLiveSlots()
        let ids = (1...3).compactMap { s.acquire(inbox: "i1", session: "s-\($0)", now: Self.t0) }
        #expect(ids.count == 3 && s.count == 3)
        let fourth = s.acquire(inbox: "i1", session: "s-4", now: Self.t0)
        #expect(fourth == nil)                                                                // the fourth slot is the list's
        let list = s.acquire(inbox: "i1", session: InboxLiveSlots.list, now: Self.t0)
        #expect(list != nil && s.count(inbox: "i1") == 4)
        let elsewhere = s.acquire(inbox: "i2", session: "s-5", now: Self.t0)
        #expect(elsewhere != nil)                                                             // each Inbox counts its own
        s.release(ids[0], abandoned: false, startedAt: Self.t0, now: Self.t0)
        let freed = s.acquire(inbox: "i1", session: "s-4", now: Self.t0)
        #expect(freed != nil)
    }

    @Test func aReadGivenUpHoldsItsSlotUntilTheInboxsWaitEnds() {
        var s = InboxLiveSlots()
        let ids = (1...3).compactMap { s.acquire(inbox: "i1", session: "s-\($0)", now: Self.t0) }
        // The screen went away 3 s into the first read: the Inbox may hold it for up to 15 s more.
        s.release(ids[0], abandoned: true, startedAt: Self.t0, now: Self.t0.addingTimeInterval(3))
        #expect(s.count == 3 && !s.running(inbox: "i1", session: "s-1"))
        let blocked = s.acquire(inbox: "i1", session: "s-5", now: Self.t0.addingTimeInterval(10))
        #expect(blocked == nil)
        // The same session again replaces the given-up read (the Inbox ends the older one in that slot).
        let again = s.acquire(inbox: "i1", session: "s-1", now: Self.t0.addingTimeInterval(10))
        #expect(again != nil && s.count == 3 && s.running(inbox: "i1", session: "s-1"))
        // After the wait has surely ended, a given-up read frees its slot.
        s.release(ids[1], abandoned: true, startedAt: Self.t0, now: Self.t0.addingTimeInterval(4))
        let later = s.acquire(inbox: "i1", session: "s-6", now: Self.t0.addingTimeInterval(TimeInterval(InboxWire.maxWaitS + 3)))
        #expect(later != nil)
        // A read given up after its wait could have ended frees its slot at once.
        var t = InboxLiveSlots()
        let x = t.acquire(inbox: "i1", session: "s-1", now: Self.t0)!
        t.release(x, abandoned: true, startedAt: Self.t0, now: Self.t0.addingTimeInterval(30))
        #expect(t.count == 0)
    }

    @Test func presenceIsReportedOnChangesAndEveryMinute() {
        var p = InboxPresencePlan()
        #expect(!p.due(now: Self.t0))                                                         // not visible: nothing
        let shown = p.update(visible: true, focus: nil)
        #expect(shown)                                                                        // became visible
        p.sent(at: Self.t0)
        let same = p.update(visible: true, focus: nil)
        #expect(!same)                                                                        // nothing changed
        let moved = p.update(visible: true, focus: "inbs_k_s-1")
        #expect(moved)                                                                        // the task on screen changed
        p.sent(at: Self.t0)
        #expect(!p.due(now: Self.t0.addingTimeInterval(30)) && p.due(now: Self.t0.addingTimeInterval(60)))
        let left = p.update(visible: false, focus: "inbs_k_s-1")
        #expect(left && p.focus == nil)                                                       // left the foreground: told once
        let still = p.update(visible: false, focus: nil)
        #expect(!still && !p.due(now: Self.t0.addingTimeInterval(600)))
    }
    @Test func thePeriodicReportComesAMinuteAfterTheLastOne() {
        var p = InboxPresencePlan()
        #expect(p.untilDue(now: Self.t0) == InboxPresencePlan.interval)                       // not visible: nothing is due
        _ = p.update(visible: true, focus: nil)
        #expect(p.untilDue(now: Self.t0) == 1)                                                // visible, nothing sent yet
        p.sent(at: Self.t0)
        // A report on a change at 70 s moves the next one to 130 s (not 180 s): never more than 60 s between two reports.
        _ = p.update(visible: true, focus: "inbs_k_s-1")
        p.sent(at: Self.t0.addingTimeInterval(70))
        #expect(p.untilDue(now: Self.t0.addingTimeInterval(70)) == 60)
        #expect(p.untilDue(now: Self.t0.addingTimeInterval(120)) == 10)
        #expect(p.due(now: Self.t0.addingTimeInterval(130)) && p.untilDue(now: Self.t0.addingTimeInterval(131)) == 1)
    }
}

// MARK: Client against a fake Inbox of 1.3

@MainActor @Suite(.serialized) struct InboxLiveClientTests {
    private func rig13(transcripts: Bool = true) async throws -> InboxRig {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: transcripts, contract: "1.3")
        try await rig.pair()
        await rig.client.setLivePauseScale(0.01)
        return rig
    }

    private func queries(_ rig: InboxRig, _ op: String) async -> [InboxQuery] { await rig.inbox.queries.filter { $0.op == op } }

    private func sessionRef(_ rig: InboxRig, _ sid: String) -> String { InboxRefs.session(InboxIDs.key(rig.inbox.aid), sid) }

    @Test func pairingDeclares13AndAnOlderPairingIsToldAgain() async throws {
        let rig = try await rig13()
        let aid = rig.inbox.aid
        #expect(rig.center.features(of: aid).isSuperset(of: InboxWire.features13))
        // A pairing made before 1.3: nothing recorded, so the Inbox is taken to know the declaration of 1.2.
        var p = try #require(rig.store.peer(aid))
        p.declared = nil
        try rig.store.put(p)
        rig.center.reload()
        #expect(rig.center.features(of: aid).isDisjoint(with: InboxWire.features13))
        let hellos = await queries(rig, "hello").count
        await rig.sync()
        #expect(await queries(rig, "hello").count == hellos + 1 && rig.store.peer(aid)?.declared == InboxWire.declaration)
        #expect(rig.center.features(of: aid).isSuperset(of: InboxWire.features13))
        await rig.sync()                                                                         // told once
        #expect(await queries(rig, "hello").count == hellos + 1)
        // An Inbox of 1.2 serves none of the features of 1.3, whatever the phone declares.
        let old = try InboxRig()
        try await old.pair()
        #expect(old.center.features(of: old.inbox.aid).isDisjoint(with: InboxWire.features13) && old.center.features(of: old.inbox.aid).contains("transcript"))
        #expect(old.center.features(of: "unknown").isEmpty)
    }

    @Test func theCacheFollowsTheCursorAndTheResetRuleReplacesIt() async throws {
        let rig = try await rig13()
        let s = await rig.inbox.startSession(prompt: "Fix the login timeout")
        await rig.inbox.agentText(s.session, "Reading the code")
        await rig.center.refreshSessions()
        let ref = sessionRef(rig, s.session)
        #expect(await rig.center.fetchTranscript(ref, .newest) == .fetched)
        #expect(rig.center.transcriptState(ref)?.cursor == (await rig.inbox.cursor(s.session)))
        #expect(rig.center.transcript(ref).map(\.text) == ["Fix the login timeout", "Reading the code"])
        // Added, changed in place, removed: the changes after the cursor.
        await rig.inbox.agentText(s.session, "The timeout comes from the token refresh.")
        let first = try #require(rig.center.transcript(ref).first?.seq)
        await rig.inbox.editEntry(s.session, first, text: "Fix the login timeout [masked]")
        #expect(await rig.center.fetchTranscript(ref, .newer) == .fetched)
        let q = try #require(await queries(rig, "transcript").last)
        #expect(q.cursor != nil && q.after == nil && q.waitS == nil)                             // the tick asks with the cursor, without waiting
        #expect(rig.center.transcript(ref).map(\.text) == ["Fix the login timeout [masked]", "Reading the code", "The timeout comes from the token refresh."])
        let second = rig.center.transcript(ref)[1].seq
        await rig.inbox.removeEntry(s.session, second)
        await rig.center.fetchTranscript(ref, .newer)
        #expect(rig.center.transcript(ref).map(\.seq) == [first, second + 1])
        #expect(rig.center.transcriptState(ref)?.cursor == (await rig.inbox.cursor(s.session)))
        // A new numbering: the answer says `reset` and its page replaces the cache.
        await rig.inbox.newEpoch(s.session)
        await rig.inbox.agentText(s.session, "Patched.")
        await rig.center.fetchTranscript(ref, .newer)
        #expect(rig.center.transcriptState(ref)?.cursor?.epoch == "ebbbbbbbb")
        #expect(rig.center.transcript(ref).last?.text == "Patched." && rig.center.transcript(ref).count == 3)
        // Removals forgotten by the Inbox: an older cursor cannot learn of them and is answered with `reset`.
        let stale = try #require(rig.center.transcriptState(ref)?.cursor)
        await rig.inbox.agentText(s.session, "More")
        await rig.inbox.forgetRemovals(s.session)
        let reset = await rig.client.transcriptChanges(ref, cursor: InboxCursor(epoch: stale.epoch, rev: max(0, stale.rev - 1)), wait: nil, deadline: nil)
        #expect(reset.outcome == .fetched && reset.changed)
        #expect(rig.center.transcript(ref).map(\.text) == ["Fix the login timeout [masked]", "The timeout comes from the token refresh.", "Patched.", "More"])
    }

    @Test func aChangeOutsideTheCacheIsNotStoredSoTheCacheHasNoGap() async throws {
        let rig = try await rig13()
        let s = await rig.inbox.startSession(prompt: "Read every file")
        for i in 2...150 { await rig.inbox.agentText(s.session, "Text \(i)") }
        await rig.center.refreshSessions()
        let ref = sessionRef(rig, s.session)
        await rig.center.fetchTranscript(ref, .newest)
        let held = rig.center.transcript(ref)
        #expect(held.count == 100 && rig.center.transcriptState(ref)?.moreOlder == true)
        let oldest = try #require(held.first?.seq)
        await rig.inbox.editEntry(s.session, oldest - 10, text: "Masked")                       // older than anything held
        await rig.inbox.editEntry(s.session, oldest + 1, text: "Masked too")
        await rig.center.fetchTranscript(ref, .newer)
        let now = rig.center.transcript(ref)
        #expect(now.count == 100 && now.first?.seq == oldest && now[1].text == "Masked too")
        #expect(rig.center.transcriptState(ref)?.first == oldest)
        // The older page brings it in its current form.
        await rig.center.fetchTranscript(ref, .older)
        #expect(rig.center.transcript(ref).first { $0.seq == oldest - 10 }?.text == "Masked")
    }

    @Test func aToolEntryThatChangedInPlaceIsFetchedAgain() async throws {
        let rig = try await rig13()
        let s = await rig.inbox.startSession(prompt: "Run the tests")
        let seq = await rig.inbox.toolCall(s.session, name: "Bash", label: "go test ./...", input: #"{"command":"go test ./..."}"#)
        await rig.center.refreshSessions()
        let ref = sessionRef(rig, s.session)
        await rig.center.fetchTranscript(ref, .newest)
        _ = await rig.center.entry(ref, seq: seq)
        #expect(rig.center.cachedEntry(ref, seq: seq)?.tool?.state == "running")
        await rig.inbox.toolDone(s.session, seq)
        await rig.center.fetchTranscript(ref, .newer)
        #expect(rig.center.transcript(ref).first { $0.seq == seq }?.tool?.state == "done")
        #expect(rig.center.cachedEntry(ref, seq: seq) == nil)
        let (d, o) = await rig.center.entry(ref, seq: seq)
        #expect(o == .fetched && d?.tool?.state == "done")
    }

    @Test func waitingReadsRunOnlyInTheForegroundWithTheTaskOnScreen() async throws {
        let rig = try await rig13()
        let s = await rig.inbox.startSession(prompt: "Fix the login timeout")
        await rig.center.refreshSessions()
        let ref = sessionRef(rig, s.session)
        await rig.center.fetchTranscript(ref, .newest)
        rig.center.watchLive(InboxSessionRef(ref))
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(await rig.client.liveSession == nil)                                            // not in the foreground
        rig.center.setForeground(true)
        #expect(await eventually { await rig.client.liveSession == ref })
        // A new step arrives through the waiting read, not the tick.
        await rig.inbox.agentText(s.session, "The timeout comes from the token refresh.")
        #expect(await eventually { rig.center.transcript(ref).last?.text == "The timeout comes from the token refresh." })
        let waits = await queries(rig, "transcript").filter { $0.waitS == InboxWire.maxWaitS && $0.cursor != nil }
        #expect(!waits.isEmpty)
        #expect(await rig.inbox.maxWaiting <= 2)                                                // one per session, and the list's
        // The tick leaves a followed session alone.
        let before = await queries(rig, "transcript").count
        _ = await rig.client.pollWatched(deadline: Date().addingTimeInterval(12), background: false)
        #expect(await queries(rig, "transcript").count - before <= 1)
        // Presence: visible, showing the session; then not visible.
        #expect(await eventually { await rig.inbox.presences.last?.visible == true })
        #expect(await rig.inbox.presences.last?.focus == s.session)
        rig.center.setForeground(false)
        #expect(await eventually { await rig.client.liveSession == nil })
        #expect(await eventually { await rig.inbox.presences.last?.visible == false })
        #expect(await eventually { await rig.inbox.waitingSessions == 0 })
        // The screen goes away: nothing is followed even in the foreground.
        rig.center.setForeground(true)
        #expect(await eventually { await rig.client.liveSession == ref })
        rig.center.watchLive(nil)
        #expect(await eventually { await rig.client.liveSession == nil })
        #expect(await rig.client.watchedSession == nil)
        // A screen that names the task (its local id) follows the task's session.
        let key = InboxIDs.key(rig.inbox.aid)
        let taskID: String? = InboxRefs.task(key, s.task)
        rig.center.watchLive(taskID)
        #expect(await eventually { await rig.client.liveSession == ref })
        let none: String? = nil
        rig.center.watchLive(none)
        #expect(await eventually { await rig.client.liveSession == nil })
        rig.center.setForeground(false)
    }

    @Test func screensSwitchingFastStayWithinFourWaitingReads() async throws {
        let rig = try await rig13()
        var refs: [String] = []
        for i in 1...6 {
            let s = await rig.inbox.startSession(prompt: "Task \(i)")
            refs.append(sessionRef(rig, s.session))
        }
        await rig.center.refreshSessions()
        for r in refs { await rig.center.fetchTranscript(r, .newest) }
        rig.center.setForeground(true)
        for r in refs {
            rig.center.watchLive(InboxSessionRef(r))
            _ = await eventually(1) { await rig.client.liveSlots.running(inbox: rig.inbox.aid, session: String(r.dropFirst(InboxRefs.sessionPrefix(InboxIDs.key(rig.inbox.aid)).count))) }
        }
        #expect(await rig.client.liveSlots.count <= InboxWire.maxWaitsDevice)
        #expect(await rig.inbox.maxWaiting <= InboxWire.maxWaitsDevice)
        let waited = await rig.inbox.queries.filter { $0.op == "transcript" && $0.waitS != nil }.count
        #expect(waited > 0)
        rig.center.watchLive(nil)
        rig.center.setForeground(false)
    }

    @Test func withoutTheTranscriptTheSessionIsFollowed() async throws {
        let rig = try await rig13(transcripts: false)
        let s = await rig.inbox.startSession(prompt: "Draft the Q1 report")
        await rig.center.refreshSessions()
        let ref = sessionRef(rig, s.session)
        _ = await rig.center.openSession(ref)
        #expect(rig.center.session(ref)?.cursor != nil)
        rig.center.watchLive(InboxSessionRef(ref))
        rig.center.setForeground(true)
        #expect(await eventually { await rig.client.liveSession == ref })
        _ = await rig.inbox.ask(s.task, text: "Which currency?", ask: InboxClientTests.question)
        #expect(await eventually { rig.center.session(ref)?.state == .waiting })
        #expect(await queries(rig, "session").contains { $0.cursor != nil && $0.waitS == InboxWire.maxWaitS })
        #expect(await queries(rig, "transcript").isEmpty)
        rig.center.setForeground(false)
    }

    @Test func aComputerWithoutLiveKeepsTodaysRefresh() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(transcripts: true)                                                   // an Inbox of 1.2
        try await rig.pair()
        await rig.client.setLivePauseScale(0.01)
        let s = await rig.inbox.startSession(prompt: "Fix it")
        await rig.center.refreshSessions()
        let ref = sessionRef(rig, s.session)
        await rig.center.fetchTranscript(ref, .newest)
        await rig.center.watch(ref)
        rig.center.setForeground(true)
        try? await Task.sleep(nanoseconds: 150_000_000)
        #expect(await rig.client.liveSession == nil)
        #expect(await queries(rig, "transcript").allSatisfy { $0.waitS == nil && $0.cursor == nil })
        #expect(await queries(rig, "presence").isEmpty)
        let n = await queries(rig, "transcript").count
        _ = await rig.client.sync(deadline: Date().addingTimeInterval(12), background: false)
        let reads = await queries(rig, "transcript")
        #expect(reads.count == n + 1 && reads.last?.after != nil)
        rig.center.setForeground(false)
    }

    @Test func subtaskFieldsAreKept() async throws {
        let rig = try await rig13()
        let parent = await rig.inbox.startSession(prompt: "Quarterly report")
        let child = await rig.inbox.startSession(prompt: "Check the figures")
        await rig.inbox.setParent(child.session, parent.session)
        let askID = await rig.inbox.ask(child.task, text: "Use the audited figures?", ask: InboxClientTests.question)
        await rig.sync()
        await rig.center.refreshSessions()
        let pref = sessionRef(rig, parent.session), cref = sessionRef(rig, child.session)
        let c = try #require(rig.center.session(cref))
        #expect(c.isSubtask && c.parentRef == pref && c.info.ref == rig.inbox.aid + "/" + child.session)
        let p = try #require(rig.center.session(pref))
        #expect(!p.isSubtask && p.children?.waiting == 1 && p.children?.asks == [askID] && p.children?.total == 1)
        // The child's request carries the parent's title; its task keeps it.
        let key = InboxIDs.key(rig.inbox.aid)
        let req = try #require(rig.store.openRequests().first { $0.askID == askID })
        #expect(req.message.task?.parentTitle == "Quarterly report")
        let meta = try #require(rig.center.taskMeta(InboxRefs.task(key, child.task)))
        #expect(meta.isSubtask && meta.parentTitle == "Quarterly report" && meta.ref == rig.inbox.aid + "/" + child.session && !meta.startedHere)
        #expect(rig.center.liveRef(for: InboxRefs.task(key, child.task)) == InboxSessionRef(cref))
        #expect(rig.center.liveRef(for: cref) == InboxSessionRef(cref))
    }

    @Test func projectsAndTheOutcomesOfAStart() async throws {
        let rig = try await rig13()
        let aid = rig.inbox.aid, key = InboxIDs.key(aid)
        let projects = await rig.center.projects(inbox: aid)
        #expect(projects.map(\.id) == ["tasks", "p-web"] && projects[0].tasks)
        // Refused by the computer: listed as Failed with the reason.
        let r1 = await rig.center.startTask(inbox: aid, text: "Fix the broken link", project: "p-gone")
        #expect(r1 == .refused(InboxReason.unknownProject))
        let failedRef = try #require(rig.center.taskRefs().first)
        let failed = try #require(rig.hub.task(failedRef))
        #expect(failed.state == .failed && rig.center.taskMeta(failed.id)?.refusal == InboxReason.unknownProject)
        #expect(await rig.center.startTask(inbox: aid, text: "Fix it", project: nil, role: "poet") == .refused(InboxReason.unknownRole))
        // Taken: listed at once under its id on the computer, the text as its first line.
        let r2 = await rig.center.startTask(inbox: aid, text: "Fix the broken link on the home page\nIt points to /old.", project: "p-web", role: "writer")
        guard case .started(let ref) = r2 else { Issue.record("not started: \(r2)"); return }
        let sent = try #require(await rig.inbox.started.last)
        #expect(ref == InboxRefs.task(key, sent.id) && sent.task?.op == "new" && sent.task?.project == "p-web" && sent.task?.role == "writer")
        let t = try #require(rig.hub.task(ref))
        #expect(t.title == "Fix the broken link on the home page" && t.state == .sent)
        let meta = try #require(rig.center.taskMeta(ref))
        #expect(meta.startedHere && meta.accepted && !meta.isSending && meta.project == "p-web")
        #expect(rig.center.conversation(ref).first?.confirmed == true)
        // The computer's messages move it on.
        await rig.inbox.milestone(sent.id, "Reading the page", n: 1, of: 2)
        await rig.sync()
        #expect(rig.hub.task(ref)?.state == .running)
        // No answer: nothing is listed.
        let count = rig.center.taskRefs().count
        await rig.inbox.drop(next: 1)
        #expect(await rig.center.startTask(inbox: aid, text: "Another", project: nil) == .unavailable)
        #expect(rig.center.taskRefs().count == count)
        // Refused here before sending.
        #expect(await rig.center.startTask(inbox: aid, text: "  ", project: nil) == .refused(InboxReason.textRequired))
        #expect(await rig.center.startTask(inbox: "unknown", text: "x", project: nil) == .unavailable)
    }

    @Test func aComputerWithoutStartIsNotAsked() async throws {
        let rig = try InboxRig()
        try await rig.pair()                                                                      // an Inbox of 1.2
        let aid = rig.inbox.aid
        #expect(await rig.center.projects(inbox: aid).isEmpty)
        let calls = await rig.inbox.calls.count
        #expect(await rig.center.startTask(inbox: aid, text: "Fix the link", project: "p-web") == .refused(InboxReason.notSupported))
        #expect(await rig.inbox.calls.count == calls && rig.center.taskRefs().isEmpty)
    }

    @Test func theDeviceGroupMarksThisPhone() async throws {
        let rig = try await rig13()
        await rig.inbox.addDevice(aid: "bafyreicardaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", name: "ANet Card 7F3A")
        let list = await rig.center.devices(inbox: rig.inbox.aid)
        #expect(list.count == 2)
        #expect(list.first { $0.isThisPhone }?.aid == rig.inbox.phoneAID)
        #expect(list.filter(\.isListedDevice).map(\.name) == ["ANet Card 7F3A"])
        #expect(rig.center.deviceLists[rig.inbox.aid]?.count == 2 && list.allSatisfy { $0.inbox == rig.inbox.aid })
    }

    // MARK: Review follow-up

    @Test func aReadGivenUpDoesNotMarkTheComputerUnreachable() async throws {
        let rig = try await rig13()
        let aid = rig.inbox.aid
        await rig.inbox.set(waitScale: 1)                                                        // a read waits up to 15 s
        await rig.inbox.setTimesOutOnCancel(true)                                                // as the node's transport ends it
        let s = await rig.inbox.startSession(prompt: "Fix the login timeout")
        await rig.center.refreshSessions()
        let ref = sessionRef(rig, s.session)
        await rig.center.fetchTranscript(ref, .newest)
        rig.center.watchLive(InboxSessionRef(ref))
        rig.center.setForeground(true)
        #expect(await eventually { await rig.inbox.waitingSessions == 1 })
        // The screen goes away during the wait.
        rig.center.watchLive(nil)
        #expect(await eventually { await rig.inbox.waitingSessions == 0 })
        #expect(await eventually { await rig.client.liveSession == nil })
        rig.center.reload()
        #expect(rig.store.peer(aid)?.lastError == nil && rig.center.unreachableSince(aid) == nil)
        // The app leaves the foreground during the wait.
        rig.center.watchLive(InboxSessionRef(ref))
        #expect(await eventually { await rig.inbox.waitingSessions == 1 })
        rig.center.setForeground(false)
        #expect(await eventually { await rig.inbox.waitingSessions == 0 })
        rig.center.reload()
        #expect(rig.store.peer(aid)?.lastError == nil && rig.center.unreachableSince(aid) == nil)
        // A call given up says nothing of the computer; a call that failed does.
        let c = rig.client
        let given = Task { () -> InboxFetchOutcome in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return await c.failed(aid, InboxCallError.timedOut)
        }
        given.cancel()
        #expect(await given.value == .unavailable && rig.store.peer(aid)?.lastError == nil)
        #expect(await c.failed(aid, InboxCallError.timedOut) == .unavailable && rig.store.peer(aid)?.lastError == "timed_out")
        rig.center.watchLive(nil)
    }

    @Test func leavingWithAHeldReadReportsNotVisibleAgainOnceItEnded() async throws {
        let rig = try await rig13()
        await rig.inbox.set(waitScale: 1)
        let s = await rig.inbox.startSession(prompt: "Fix the login timeout")
        await rig.center.refreshSessions()
        let ref = sessionRef(rig, s.session)
        await rig.center.fetchTranscript(ref, .newest)
        rig.center.watchLive(InboxSessionRef(ref))
        rig.center.setForeground(true)
        #expect(await eventually { await rig.inbox.waitingSessions == 1 })
        rig.center.setForeground(false)
        // Told at once, and again once the read the Inbox may still hold has surely ended (17 s and 1 s; scaled in tests).
        #expect(await eventually { await rig.inbox.presences.filter { $0.visible == false }.count == 2 })
        #expect(await rig.inbox.presences.last?.visible == false)
        // Coming back before then: the second report is not made.
        rig.center.setForeground(true)
        #expect(await eventually { await rig.inbox.waitingSessions == 1 })
        rig.center.setForeground(false)
        rig.center.setForeground(true)
        try? await Task.sleep(nanoseconds: 400_000_000)
        #expect(await rig.inbox.presences.last?.visible == true)
        rig.center.watchLive(nil)
        rig.center.setForeground(false)
    }

    @Test func aStartWhileHiIsLockedSendsNothing() async throws {
        let rig = try await rig13()
        let aid = rig.inbox.aid
        await rig.client.setLockCheck { true }
        let calls = await rig.inbox.calls.count
        let o = await rig.center.startTask(inbox: aid, text: "Fix the broken link", project: "p-web")
        #expect(o == .refused(InboxANetClient.locked) && InboxStartRefusal(code: InboxANetClient.locked) == .locked)
        #expect(await rig.inbox.calls.count == calls && rig.center.taskRefs().isEmpty)
        await rig.client.setLockCheck { false }
        let o2 = await rig.center.startTask(inbox: aid, text: "Fix the broken link", project: "p-web")
        guard case .started(_) = o2 else { Issue.record("not started: \(o2)"); return }
    }

    @Test func aChangeAnswerWithoutACacheIsDropped() async throws {
        let rig = try await rig13()
        let s = await rig.inbox.startSession(prompt: "Fix it")
        await rig.center.refreshSessions()
        let ref = sessionRef(rig, s.session)
        // The cache was purged while the read waited: the changes after the cursor are not a page.
        let changes = #"{"entries":[{"seq":9,"role":"agent","text":"b"}],"first":9,"last":9,"more":true,"epoch":"eaaaaaaaa","rev":70,"removed":[],"reset":false}"#
        let page = try JSONDecoder().decode(InboxTranscriptPage.self, from: Data(changes.utf8))
        let kept = await rig.client.applyTranscriptChanges(page, ref: ref, at: Date())
        #expect(!kept && rig.center.transcript(ref).isEmpty && rig.center.transcriptState(ref) == nil)
        // A reset is the newest page: it starts the cache.
        let fresh = #"{"entries":[{"seq":1,"role":"user","text":"Fix it"}],"first":1,"last":1,"more":false,"epoch":"eaaaaaaaa","rev":71,"reset":true}"#
        let reset = try JSONDecoder().decode(InboxTranscriptPage.self, from: Data(fresh.utf8))
        let started = await rig.client.applyTranscriptChanges(reset, ref: ref, at: Date())
        #expect(started && rig.center.transcript(ref).map(\.seq) == [1])
        #expect(rig.center.transcriptState(ref)?.cursor == InboxCursor(epoch: "eaaaaaaaa", rev: 71))
    }

    @Test func aFailureOfTheNodeLeavesTheDeclarationToBeToldAgain() async throws {
        let rig = try await rig13()
        let aid = rig.inbox.aid
        var p = try #require(rig.store.peer(aid))
        p.declared = nil
        try rig.store.put(p)
        rig.center.reload()
        // The node fails the call once (no answer in time): nothing is recorded, and the next sync declares again.
        await rig.inbox.refuseHello(["no_answer"])
        let hellos = await queries(rig, "hello").count
        await rig.sync()
        #expect(await queries(rig, "hello").count == hellos + 1 && rig.store.peer(aid)?.declared == nil)
        #expect(rig.center.features(of: aid).isDisjoint(with: InboxWire.features13))
        await rig.sync()
        #expect(await queries(rig, "hello").count == hellos + 2 && rig.store.peer(aid)?.declared == InboxWire.declaration)
        #expect(rig.center.features(of: aid).isSuperset(of: InboxWire.features13))
        // A refusal by the Inbox itself stands for this declaration and is not repeated.
        var q = try #require(rig.store.peer(aid))
        q.declared = nil
        try rig.store.put(q)
        await rig.inbox.refuseHello(["bad_contract"])
        await rig.sync()
        #expect(rig.store.peer(aid)?.declared == "refused " + InboxWire.declaration)
        await rig.sync()
        #expect(await queries(rig, "hello").count == hellos + 3)
    }

    @Test func aNewDeclarationCountsAtOnceAndKeepsWithinTheSyncDeadline() async throws {
        let rig = try await rig13()
        let aid = rig.inbox.aid
        var p = try #require(rig.store.peer(aid))
        p.declared = nil
        try rig.store.put(p)
        rig.center.reload()
        #expect(rig.center.features(of: aid).isDisjoint(with: InboxWire.features13))
        // As the runtime syncs: the client directly, no reload of the center by the caller.
        let syncDeadline = Date().addingTimeInterval(9)
        _ = await rig.client.sync(deadline: syncDeadline, background: true)
        #expect(rig.center.features(of: aid).isSuperset(of: InboxWire.features13))
        #expect(await eventually { rig.center.peers.first { $0.aid == aid }?.features.isSuperset(of: InboxWire.features13) == true })
        let calls = await rig.inbox.calls, deadlines = await rig.inbox.deadlines
        let i = try #require(calls.lastIndex { $0.1 == "hello" })
        #expect(deadlines[i] <= syncDeadline)
    }

    @Test func anEntryThatAgesOutTakesItsWholeCacheWithIt() throws {
        let rig = try InboxRig()
        let day0 = Date(), day20 = day0.addingTimeInterval(20 * 86_400)
        func e(_ seq: Int64) -> InboxTranscriptEntry { InboxTranscriptEntry(seq: seq, role: "agent", text: "\(seq)") }
        // Day 0: a page of three entries; day 20: one changed entry and the state with its cursor written again.
        try rig.store.putEntries([e(1), e(2), e(3)], session: "inbs_k_s-1", at: day0)
        try rig.store.putEntries([e(2)], session: "inbs_k_s-1", at: day20)
        try rig.store.putTranscriptState(InboxTranscriptState(first: 1, last: 3, fetchedAt: day20, cursor: InboxCursor(epoch: "eaaaaaaaa", rev: 9)), session: "inbs_k_s-1")
        try rig.store.putEntries([e(1)], session: "inbs_k_s-2", at: day20)
        try rig.store.putTranscriptState(InboxTranscriptState(first: 1, last: 1, fetchedAt: day20), session: "inbs_k_s-2")
        rig.store.prune(now: day0.addingTimeInterval(31 * 86_400))
        #expect(rig.store.transcriptState(session: "inbs_k_s-1") == nil && rig.store.entries(session: "inbs_k_s-1").isEmpty)
        #expect(rig.store.transcriptState(session: "inbs_k_s-2") != nil && rig.store.entries(session: "inbs_k_s-2").count == 1)
    }
}
