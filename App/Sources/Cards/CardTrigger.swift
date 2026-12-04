import Foundation
import HiAgent
import HiCore
import HiIntent
import OSLog

private let triggerLog = Logger(subsystem: "chat.anet.hi", category: "cards")

/// Background time for a consider run already in flight when the app leaves (one `beginBackgroundTask`, not in a loop).
protocol CardBackgroundTime {
    func begin(expiration: @escaping @MainActor () -> Void) -> Int?
    func end(_ token: Int)
}

/// When a moment is offered to the consider run (doc 31 section 2.1).
///
/// T1 note kept and T2 reminder (8 s settle, then re-read), T3 chat conversation ended (a: a send routed elsewhere, b: the app went to
/// the background, considered on the next foreground, c: 15 min after the last turn while active), T4 local run done (3 s settle).
/// A trigger records a **pending moment** (in memory; T1/T2/T4 also in Vault kv, ids and kinds only). Consider runs start **only while the
/// app is active**, one at a time, newest first; pending moments older than 6 h are dropped and at most 3 are kept.
@MainActor
final class CardTrigger {
    static var shared: CardTrigger?

    struct Item { var text: String; var notOwnerWords: Bool }
    struct RunInfo { var done: Bool; var goal: String; var result: String; var turns: Int; var hasContext: Bool }
    struct Turn { var id: String; var question: String; var answer: String; var done: Bool; var at: Date }
    struct GateState { var availability: CardAvailability; var attempts: Int; var painting: Int; var lastEnqueued: Date? }

    struct Environment {
        var now: () -> Date = { Date() }
        /// A Vault item's owner text; nil when it is gone or deleted.
        var item: (String) -> Item? = { _ in nil }
        /// T1/T2 re-read: the router's outcome for this item is still note / remind (no Change to something else).
        var outcomeStill: (String, CardPolicy.Trigger) -> Bool = { _, _ in true }
        var chatTurns: () -> [Turn] = { [] }
        var run: (String) -> RunInfo? = { _ in nil }
        /// T4 duplicate rule: a card with `source_run` or `item_id` = the run, or for a memory the run created.
        var runHasCard: (String) async -> Bool = { _ in false }
        var gate: () -> GateState = { GateState(availability: .off, attempts: 0, painting: 0, lastEnqueued: nil) }
        var consider: (CardMoment) async -> CardConsider.Result = { _ in CardConsider.Result(outcome: .skip, sentRequest: false, calls: 0, turns: 0) }
        /// A request left the phone: Index "Sent today".
        var countSent: () -> Void = {}
        var random: () -> Double = { Double.random(in: 0..<1) }
        /// Wake `pump()` at this time (production: a sleeping task; tests drive `pump()` themselves).
        var schedule: (Date) -> Void = { _ in }
        var detectors: () -> [any PrivacyDetector] = { [RegexDetector()] }
        var background: (any CardBackgroundTime)?
        var savePending: (CardVault.Pending) -> Void = { _ in }
        var removePending: (String) -> Void = { _ in }
        var loadPending: () -> [CardVault.Pending] = { [] }
    }

    struct Pending: Equatable {
        var trigger: CardPolicy.Trigger
        var itemID: String
        var dueAt: Date
        var recordedAt: Date
        var turnIDs: [String] = []
        /// Debug "Consider last note": the random gate is bypassed.
        var forced = false
    }

    var env: Environment
    private(set) var pending: [Pending] = []
    private(set) var isActive: Bool
    private(set) var inFlight: Pending?
    private var runTask: Task<Void, Never>?
    private var generation = 0
    private var bgToken: Int?
    /// T3: the last turn already offered (or recorded), and when the latest chat turn started.
    private var chatBoundary: String?
    private var lastChatAt: Date?

    init(env: Environment, active: Bool) {
        self.env = env
        isActive = active
        let now = env.now()
        pending = env.loadPending().map { Pending(trigger: $0.trigger, itemID: $0.itemID, dueAt: $0.dueAt, recordedAt: $0.recordedAt) }
            .filter { now.timeIntervalSince($0.recordedAt) <= CardPolicy.pendingMaxAge }
        chatBoundary = env.chatTurns().last?.id
    }

    // MARK: hooks

    /// `NoteSession.perform` succeeded (T1 / T2, and T3 rule a).
    func sent(_ r: SendReceipt, reminderFailed: Bool = false) {
        let now = env.now()
        switch r.mode {
        case .note: if let id = r.id { recordNote(id, now: now) }
        case .remind: if let id = r.id, !reminderFailed { record(Pending(trigger: .remind, itemID: id, dueAt: now + CardPolicy.noteSettle, recordedAt: now)) }
        default: break
        }
        if r.mode == .chat {
            lastChatAt = now
            env.schedule(now + CardPolicy.chatIdle + 1)
        } else if r.mode != .reply {
            endConversation(due: now)
        }
    }

    /// `LocalAgent.onRunFinished` (T4).
    func runFinished(_ requestID: String) {
        guard let r = env.run(requestID), r.done, !r.result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, r.turns >= 2, !r.hasContext else { return }
        let now = env.now()
        record(Pending(trigger: .run, itemID: requestID, dueAt: now + CardPolicy.runSettle, recordedAt: now))
    }

    /// Scene phase. Background: T3 rule b (the conversation is recorded now, considered on the next foreground).
    func sceneChanged(active: Bool) {
        isActive = active
        if active { pump() } else { endConversation(due: env.now()) }
    }

    /// Debug Developer row: T1 on the newest note, random gate bypassed.
    func considerNow(itemID: String) {
        let now = env.now()
        record(Pending(trigger: .note, itemID: itemID, dueAt: now, recordedAt: now, forced: true))
    }

    // MARK: recording

    private func recordNote(_ id: String, now: Date) {
        // Several notes in one settle window: the longest only.
        var keep = Pending(trigger: .note, itemID: id, dueAt: now + CardPolicy.noteSettle, recordedAt: now)
        for p in pending where p.trigger == .note && p.dueAt > now && !p.forced {
            let a = env.item(p.itemID)?.text ?? "", b = env.item(keep.itemID)?.text ?? ""
            if StageScale.weightedLength(a) > StageScale.weightedLength(b) { keep.itemID = p.itemID }
            drop(p)
        }
        record(keep)
    }

    private func record(_ p: Pending) {
        pending.removeAll { $0.itemID == p.itemID }
        pending.append(p)
        if p.trigger != .chat {
            env.savePending(CardVault.Pending(trigger: p.trigger, itemID: p.itemID, offered: [], dueAt: p.dueAt, recordedAt: p.recordedAt))
        }
        trim()
        env.schedule(p.dueAt)
        pump()
    }

    private func drop(_ p: Pending) {
        pending.removeAll { $0.itemID == p.itemID }
        if p.trigger != .chat { env.removePending(p.itemID) }
    }

    /// Older than 6 h: dropped. At most 3 kept (the newest win).
    private func trim() {
        let now = env.now()
        for p in pending where now.timeIntervalSince(p.recordedAt) > CardPolicy.pendingMaxAge { drop(p) }
        let sorted = pending.sorted { $0.recordedAt > $1.recordedAt }
        for p in sorted.dropFirst(CardPolicy.maxPending) { drop(p) }
    }

    /// T3: the finished turns since the last offered conversation; >= 2 make a pending moment (memory only).
    private func endConversation(due: Date) {
        let turns = env.chatTurns()
        let start = chatBoundary.flatMap { b in turns.firstIndex { $0.id == b } }.map { $0 + 1 } ?? 0
        let convo = turns.dropFirst(start).filter { $0.done && !$0.answer.isEmpty }
        lastChatAt = nil
        guard let last = convo.last else { return }
        chatBoundary = last.id
        guard convo.count >= 2 else { return }
        record(Pending(trigger: .chat, itemID: last.id, dueAt: due, recordedAt: env.now(), turnIDs: convo.map(\.id)))
    }

    // MARK: running

    /// Starts the newest due moment, only while active and with nothing in flight. Also the scheduled wake.
    func pump() {
        let now = env.now()
        if let at = lastChatAt, now >= at + CardPolicy.chatIdle, isActive { endConversation(due: now) }
        trim()
        guard isActive, inFlight == nil else { return }
        guard let next = pending.filter({ $0.dueAt <= now }).max(by: { $0.recordedAt < $1.recordedAt }) else { return }
        pending.removeAll { $0.itemID == next.itemID }
        inFlight = next
        generation += 1
        let gen = generation
        runTask = Task { [weak self] in await self?.run(next, generation: gen) }
    }

    private func run(_ p: Pending, generation gen: Int) async {
        guard let moment = await moment(for: p) else { finish(p, generation: gen, result: nil); return }
        let g = env.gate()
        var gate = CardPolicy.Gate(trigger: p.trigger, availability: g.availability, lastEnqueuedAt: g.lastEnqueued, now: env.now(),
                                   paintingCount: g.painting, attemptsToday: g.attempts, text: moment.text)
        if p.trigger == .note || p.trigger == .remind { gate.notOwnerWords = env.item(p.itemID)?.notOwnerWords ?? true }
        let decision = CardPolicy.shouldConsider(gate, detectors: env.detectors(), random: p.forced ? { 0 } : env.random)
        guard decision == .consider else {
            if case .skip(let why) = decision { triggerLog.info("cards pre-gate skip \(why, privacy: .public)") }
            finish(p, generation: gen, result: nil)
            return
        }
        beginBackground(p, generation: gen)
        let result = await env.consider(moment)
        // Counted even when the run expired meanwhile: the request already went out (Index "Sent today" is a privacy display).
        if result.sentRequest { env.countSent() }
        guard gen == generation else { return }      // expired and returned to pending meanwhile
        finish(p, generation: gen, result: result)
    }

    /// The moment's text, re-read now; nil drops it (gone, changed, or already painted by the run itself).
    private func moment(for p: Pending) async -> CardMoment? {
        switch p.trigger {
        case .note, .remind:
            guard let item = env.item(p.itemID), env.outcomeStill(p.itemID, p.trigger) else { return nil }
            let text = CardMoment.noteText(item.text)
            return CardMoment(trigger: p.trigger, itemID: p.itemID, offered: CardPolicy.offered(for: p.trigger, text: text), text: text)
        case .chat:
            let turns = env.chatTurns().filter { p.turnIDs.contains($0.id) && $0.done }
            guard turns.count >= 2 else { return nil }
            return CardMoment(trigger: .chat, itemID: p.itemID, offered: [.talk], text: CardMoment.chatText(turns.map { ($0.question, $0.answer) }), turnIDs: p.turnIDs)
        case .run:
            guard let r = env.run(p.itemID), r.done, !r.hasContext, r.turns >= 2 else { return nil }
            if await env.runHasCard(p.itemID) { return nil }
            return CardMoment(trigger: .run, itemID: p.itemID, offered: [.talk, .idea], text: CardMoment.runText(goal: r.goal, result: r.result))
        case .explicit:
            return nil
        }
    }

    private func finish(_ p: Pending, generation gen: Int, result: CardConsider.Result?) {
        guard gen == generation else { return }
        if let result {
            triggerLog.info("cards consider \(result.logLine, privacy: .public)")
        }
        if p.trigger != .chat { env.removePending(p.itemID) }
        inFlight = nil
        runTask = nil
        endBackground()
        pump()
    }

    // MARK: background time (one task, only for a run already in flight)

    private func beginBackground(_ p: Pending, generation gen: Int) {
        guard bgToken == nil, let bg = env.background else { return }
        bgToken = bg.begin { [weak self] in
            guard let self, gen == self.generation, let cur = self.inFlight else { return }
            // Out of time: cancel the run; the moment goes back to pending (considered on the next foreground).
            self.generation += 1
            self.runTask?.cancel()
            self.runTask = nil
            self.inFlight = nil
            self.pending.append(cur)
            self.endBackground()
        }
    }

    private func endBackground() {
        if let t = bgToken { env.background?.end(t) }
        bgToken = nil
    }
}
