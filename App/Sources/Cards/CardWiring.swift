import Foundation
import HiAgent
import HiCore
import HiIntent
import UIKit

/// Builds the live cards pieces once per process (called from `AppModel.init`). With `-HiCards …` (Debug fixtures) nothing live is made.
@MainActor
enum CardWiring {
    /// The live store, when this process made one (the kernel's task runs paint through it).
    private(set) static var live: LiveCardStore?

    static var fixtureRequested: Bool { ProcessInfo.processInfo.arguments.contains("-HiCards") }

    static func start(model: AppModel) {
        guard !fixtureRequested, live == nil else { return }
        CardKey.shared.bootstrap()
        CardPainterSession.shared.activate()
        let cards = CardVault(vault: model.vault)
        var inputs = LiveCardStore.Inputs()
        inputs.cloudReady = { [weak model] in
            guard let s = model?.settings else { return false }
            return s.modelSource != .local && s.llmConfig != nil
        }
        let store = LiveCardStore(cards: cards, handoff: CardPainterSession.shared, inputs: inputs)
        live = store
        if CardStores.shared.current == nil { CardStores.shared.current = store }
        CardTrigger.shared = makeTrigger(store: store, cards: cards, model: model)
        LocalAgent.shared.onRunFinished = { run in CardTrigger.shared?.runFinished(run.id) }
        LocalAgent.shared.onRunKept = { requestID, memoryID in CardWiring.live?.relinkRun(requestID: requestID, memoryID: memoryID) }
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CardTrigger.shared?.sceneChanged(active: true) }
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CardTrigger.shared?.sceneChanged(active: false) }
        }
        #if DEBUG
        liveNoteIfRequested(model: model)
        #endif
    }

    #if DEBUG
    /// `-HiCardsLiveNote "<text>"` (Debug, the 6.1 live acceptance run without UI): saves the text as a note in the real vault and
    /// considers it like the Developer row "Consider last note" (random gate bypassed). The consider run starts once the app is active.
    private static func liveNoteIfRequested(model: AppModel) {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-HiCardsLiveNote"), i + 1 < args.count else { return }
        let id = "mem_live_" + UUID().uuidString.prefix(8).lowercased()
        guard (try? model.vault.upsert(MemoryItem(id: id, kind: .text, entry: .hiInput, userText: args[i + 1]))) != nil else { return }
        CardTrigger.shared?.considerNow(itemID: id)
    }
    #endif

    /// The session the triggers read chat turns and the router from (set by the first `NoteSession` that sends).
    static weak var session: NoteSession?

    private static func makeTrigger(store: LiveCardStore, cards: CardVault, model: AppModel) -> CardTrigger {
        let vault = model.vault
        var env = CardTrigger.Environment()
        env.item = { id in
            guard let m = (try? vault.get(id: id)) ?? nil, m.deletedAt == nil else { return nil }
            let text = m.userText ?? ""
            return CardTrigger.Item(text: text, notOwnerWords: m.entry == .agent || (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !m.assets.isEmpty))
        }
        env.outcomeStill = { id, trigger in
            guard let o = CardWiring.session?.router.outcome, o.noteID == id else { return true }
            return o.mode == (trigger == .remind ? .remind : .note)
        }
        env.chatTurns = {
            (CardWiring.session?.chat.turns ?? []).map { t in
                CardTrigger.Turn(id: t.id, question: t.question, answer: t.answer, done: t.phase == .done, at: t.at)
            }
        }
        env.run = { id in
            guard let r = LocalAgent.shared.run(id) else { return nil }
            return CardTrigger.RunInfo(done: r.phase == .done, goal: r.text, result: r.result, turns: r.turns, hasContext: r.hasContext)
        }
        env.runHasCard = { requestID in
            if !cards.rows(sourceRun: requestID).isEmpty || !cards.rows(itemID: requestID).isEmpty { return true }
            guard let rid = LocalAgent.shared.run(requestID)?.runID else { return false }
            for mem in await HarnessHost.shared.kernelEngine.createdMemories(run: rid) where !cards.rows(itemID: mem).isEmpty { return true }
            return false
        }
        env.gate = {
            CardTrigger.GateState(availability: store.computeAvailability(), attempts: cards.attempts(on: store.dayKey),
                                  painting: cards.paintingCount(), lastEnqueued: cards.lastEnqueuedAt)
        }
        env.consider = { moment in
            let (stream, g) = HiKernelFactory.lightStream(auth: HarnessHost.gatewayAuth, transport: HarnessHost.modelTransport, privacy: HarnessHost.privacyProvider)
            let used = cards.usedToday()
            let ctx = CardConsiderContext(now: Date(), calendar: .autoupdatingCurrent, region: Locale.autoupdatingCurrent.region?.identifier,
                                          language: LanguageStore.current.rawValue, palettesUsed: used.palettes, subjectsUsed: used.scenes)
            return await CardConsider.run(moment: moment, context: ctx, model: HarnessHost.kernelConfiguration.model, stream: stream, guard: g, painter: store)
        }
        env.countSent = { try? cards.incrementSent(on: store.dayKey) }
        env.detectors = { [weak model] in model?.privacy.detectors() ?? [RegexDetector()] }
        env.schedule = { at in
            Task { @MainActor in
                let wait = max(0, at.timeIntervalSinceNow)
                try? await Task.sleep(for: .seconds(wait))
                CardTrigger.shared?.pump()
            }
        }
        env.background = UIKitCardBackgroundTime()
        env.savePending = { try? cards.savePending($0) }
        env.removePending = { cards.removePending(itemID: $0) }
        env.loadPending = { cards.pending() }
        return CardTrigger(env: env, active: UIApplication.shared.applicationState == .active)
    }
}

/// One `beginBackgroundTask` for a consider run already in flight (lint-bg: never in a loop).
@MainActor
final class UIKitCardBackgroundTime: CardBackgroundTime {
    private let time = UIKitBackgroundTime()
    func begin(expiration: @escaping @MainActor () -> Void) -> Int? {
        time.beginTask(name: "hi.cards.consider", expiration: { Task { @MainActor in expiration() } })
    }
    func end(_ token: Int) { time.endTask(token) }
}
