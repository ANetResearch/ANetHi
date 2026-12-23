import Foundation
import Testing
import HiCore
@testable import ANetHi

// ANet Inbox contract 1.2 in the app: the runtime's wakes drive the real client over a fake Inbox. A background wake (a refresh, a
// push) syncs messages and never fetches a transcript; the foreground tick fetches the newer entries of the conversation on screen
// while its session works. The words of the session screens: state, unreachable computer, resume refusals.

private nonisolated final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = Date()
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
}

@MainActor
private func runtime(_ client: InboxANetClient, clock: Clock) -> HarnessRuntime {
    let s = HarnessSettings(defaults: UserDefaults(suiteName: "harness.sessions.\(UUID().uuidString)")!)
    s.enabled = true
    let node = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: DebugHarnessParts.peers(paired: false))
    var env = RuntimeEnvironment.neutral
    env.now = { clock.now }
    return HarnessRuntime(node: node, engine: FakeHarnessEngine(), scheduler: RecordingScheduler(), notifier: RecordingNotifier(), env: env,
                          settings: s, inbox: client)
}

@Suite @MainActor struct InboxSessionAppTests {
    @Test func backgroundWakesNeverFetchATranscriptAndTheForegroundTickDoes() async throws {
        let fake = FakeInbox()
        await fake.set(transcripts: true)
        let vault = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("sessions-\(UUID())"))
        let client = InboxANetClient(store: try InboxVault(vault: vault), transport: fake)
        try await client.pair(await fake.pairText)
        let s = await fake.startSession(prompt: "Fix the panic in the soak test")
        await client.refreshSessions()
        let ref = InboxRefs.session(InboxIDs.key(fake.aid), s.session)
        #expect(await client.transcript(ref, .newest) == .fetched)                 // the owner opened the conversation
        await client.watch(ref)
        await fake.agentText(s.session, "Found it: the eviction loop.")
        func transcriptCalls() async -> [InboxQuery] { await fake.queries.filter { $0.op == "transcript" } }
        let clock = Clock()
        let rt = runtime(client, clock: clock)

        // A refresh and a push wake run in the background: messages only.
        _ = await rt.wake(reason: .refresh, deadline: .after(30))
        clock.advance(10)
        _ = await rt.wake(reason: .notification, deadline: .after(25))
        #expect(await transcriptCalls().count == 1)
        #expect(await fake.queries.contains { $0.op == "sync" })

        // The foreground: the first tick polls `after=last` while the session works.
        clock.advance(10)
        _ = await rt.wake(reason: .foreground, deadline: .none)
        let calls = await transcriptCalls()
        #expect(calls.count == 2 && calls.last?.after == 1)
        #expect(client.store.entries(session: ref).last?.text == "Found it: the eviction loop.")

        // The conversation leaves the screen: the next tick fetches nothing.
        await client.watch(nil)
        clock.advance(10)
        _ = await rt.poll()
        #expect(await transcriptCalls().count == 2)
    }

    @Test func theSessionWordsNameTheComputerAndTheRefusal() {
        let c = "ink-mac"
        #expect(InboxSessionText.say(.refused(InboxReason.resumeOff), computer: c)?.contains(c) == true)
        #expect(InboxSessionText.say(.refused(InboxReason.sessionBusy), computer: c)?.contains(c) == true)
        #expect(InboxSessionText.say(.refused(InboxReason.unknownSession), computer: c)?.contains(c) == true)
        #expect(InboxSessionText.say(.resumed("t-2"), computer: c)?.contains(c) == true)
        #expect(InboxSessionText.say(.input, computer: c) == nil)
        // Every refusal of 1.2 has its own line; `bad_op` names ANet on the computer (ia-spec 3.6: never "ANet Inbox"), the switches name the owner's command.
        let codes = [InboxReason.noAgent, InboxReason.sessionsOff, InboxReason.badOp, InboxReason.transcriptOff, InboxReason.transcriptGone, InboxReason.unknown,
                     InboxReason.resumeOff, InboxReason.sessionBusy, InboxReason.unknownSession]
        let lines = codes.map { InboxSessionText.refusal($0, computer: c) }
        #expect(Set(lines).count == codes.count && !lines.contains(V4.node("inbox.task.refused")))
        #expect(InboxSessionText.refusal(InboxReason.badOp, computer: c).contains("ANet"))
        #expect(InboxSessionText.refusal(InboxReason.transcriptOff, computer: c).contains("anet-inbox policy set transcripts compact"))
        #expect(InboxSessionText.refusal(InboxReason.resumeOff, computer: c).contains("anet-inbox policy set resume true"))
        #expect(V4.node("inbox.session.ended.noresume", c).contains("anet-inbox policy set resume true"))
        #expect(InboxSessionText.explained(.refused(InboxReason.sessionsOff)) == InboxReason.sessionsOff && InboxSessionText.explained(.unavailable) == nil)
        #expect(!InboxSessionText.shown(InboxSessionText.refusal(InboxReason.transcriptOff, computer: c)).contains("anet-inbox"))   // not broken at the hyphen
        for key in ["inbox.session.working", "inbox.session.idle", "inbox.session.ended", "inbox.session.show", "inbox.action.session"] {
            #expect(V4.node(key) != key)                                              // every key resolves in the catalog
        }
        #expect(V4.node("inbox.session.unreachable", c, "14:02").contains(c) && V4.node("inbox.session.unreachable", c, "14:02").contains("14:02"))
        #expect(V4.node("inbox.session.continue", c).contains(c))
    }
}
