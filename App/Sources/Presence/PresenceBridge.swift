import ActivityKit
import Foundation
import HiCore
import OSLog

private let presenceLog = Logger(subsystem: "chat.anet.hi", category: "presence")

/// Kernel status stream -> the ONE Live Activity of the agent (doc 17 s7, s10; owner decision D6).
///
/// - One activity for the whole agent. It shows the most urgent unfinished run (`PresenceMapper.select`) and says how many others exist.
///   Runs never start a second activity; a finished card that is still lingering is ended before a new one starts.
/// - Updates go through `PresenceCoalescer`; `alertConfiguration` is passed only when the card enters needs-attention.
/// - `staleDate` = last update + 5 min, so a process that was suspended or killed shows "last update" instead of "working";
///   it is nil once nothing executes here ("Continues when iOS allows" does not go stale).
/// - End: completed / failed -> final content, dismissed after 15 min; stopped by the owner -> immediately.
/// - Launch: `start` adopts one leftover activity whose run is still unfinished and ends every other one.
/// - The run lifecycle, place and network facts come in as plain calls (`ingest`, `placeChanged`, `networkChanged`), so tests need no ActivityKit.
/// - Every ActivityKit call (request aside, which is synchronous) goes through one serial chain (`perform`): an `end` can never overtake the
///   `update` before it, and two updates arrive in the order they were decided, whatever ActivityKit does inside its own awaits.
/// - The stream can miss a change only in the moment between reading the open runs and subscribing; `resync` closes that gap at start and on
///   every return to the foreground (a run that ended meanwhile would otherwise keep a "working" card).
@MainActor
final class PresenceBridge {
    static let shared = PresenceBridge()

    static let staleAfter: TimeInterval = 5 * 60
    static let finishedDismissal: TimeInterval = 15 * 60

    var host: any PresenceActivityHosting
    var settings: PresenceSettings
    var clock: () -> Date = { Date() }
    var sleeper: (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    /// Risk of a waiting approval (0/1/2), nil when unknown. The real one reads the hub's vault.
    var approvalRisk: (String) -> Int? = { _ in nil }
    var computerName: () -> String? = { nil }
    /// Every status that reaches the bridge, with the words the card uses for it (the continued-task card mirrors them).
    var onStatus: ((RunStatus, _ title: String, _ step: String) -> Void)?
    /// The one activity appeared or went away (the old per-task cards step aside while it exists).
    var onActivityChanged: (() -> Void)?
    /// One line per ActivityKit call (DEBUG trace file; nil in release).
    var trace: ((String) -> Void)?

    private(set) var place: ExecutionPlace = .localForeground
    private(set) var networkLost = false
    private(set) var current: AgentPresenceAttributes.ContentState?
    /// The last content handed to ActivityKit, including the final one of an ended card (the debug mirror shows it).
    private(set) var lastSent: AgentPresenceAttributes.ContentState?
    /// Number of updates sent to the system (requests count once); tests and the debug status line read it.
    private(set) var sentCount = 0
    private(set) var requestFailed = false

    private var order: [String] = []
    private var statuses: [String: RunStatus] = [:]
    /// "Reading page 2" on the step ticker (expanded island and Lock Screen).
    private var tally = PresenceStepTally()
    private var activity: (any PresenceActivity)?
    private var lingering: (any PresenceActivity)?
    private var shownRun: String?
    private var coalescer = PresenceCoalescer()
    private var timer: Task<Void, Never>?
    private var stream: Task<Void, Never>?
    private var started = false
    private var control: (any HarnessControl)?
    /// The serial chain of ActivityKit calls.
    private var ops: Task<Void, Never>?
    /// Two-tap Stop: the run whose Stop was tapped once, and a token so an old disarm cannot cancel a newer arm.
    private var armed: (run: String, token: Int)?
    private var armToken = 0

    init(host: any PresenceActivityHosting = SystemPresenceHost(), settings: PresenceSettings = .shared) {
        self.host = host; self.settings = settings
    }

    var hasActivity: Bool { activity != nil }
    var shownRunID: String? { shownRun }

    // MARK: lifecycle

    /// Reads the unfinished runs, cleans up what a previous launch left, then follows the stream. Idempotent.
    func start(control: any HarnessControl) async {
        guard !started else { return }
        started = true
        self.control = control
        // Subscribe before reading, so a change after the read is in the stream. Consume only after the leftovers are adopted: a status ingested
        // before that would request a second activity next to the leftover.
        let updates = control.statusUpdates(for: nil)
        for s in await control.activeStatuses() { remember(s) }
        adoptOrEndLeftovers()
        reconcile()
        stream = Task { [weak self] in
            for await s in updates { self?.ingest(s) }
        }
        await resync()
    }

    func stop() { stream?.cancel(); stream = nil; started = false; timer?.cancel(); timer = nil; control = nil }

    /// Ask the kernel again: the open runs, and the final status of every run the card still believes open. Changes go through `ingest`.
    func resync() async {
        guard let control else { return }
        let open = await control.activeStatuses()
        let openIDs = Set(open.map(\.run.raw))
        var fresh = open
        for id in order where statuses[id]?.isFinished == false && !openIDs.contains(id) {
            if let s = await control.status(of: HarnessRunID(raw: id)) { fresh.append(s) }
        }
        for s in fresh where statuses[s.run.raw] != s { ingest(s) }
    }

    /// Wait until every ActivityKit call decided so far has been made (tests, and the end of a background control call).
    func drain() async { await ops?.value }

    /// Runs `op` after every call queued before it.
    private func perform(_ op: @escaping @MainActor () async -> Void) {
        let prev = ops
        ops = Task { @MainActor in
            await prev?.value
            await op()
        }
    }

    /// Orphan cleanup (doc 17 s7.2 "next launch"): keep one activity whose run is unfinished, end every other one at once.
    func adoptOrEndLeftovers() {
        let open = Set(statuses.values.filter { !$0.isFinished }.map { $0.run.raw })
        for a in host.existing() {
            if activity == nil, open.contains(a.state.runID) {
                trace?("PRESENCE adopt \(a.state.runID)")
                activity = a; shownRun = a.state.runID
                coalescer.reset(); coalescer.didSend(a.state, at: clock())
                current = a.state; lastSent = a.state
                onActivityChanged?()
            } else {
                presenceLog.info("ending a leftover presence activity")
                trace?("PRESENCE end-leftover \(a.state.runID)")
                perform { await a.end(nil, dismissal: .immediate) }
            }
        }
    }

    // MARK: inputs

    private func remember(_ s: RunStatus) {
        if statuses[s.run.raw] == nil { order.append(s.run.raw) }
        statuses[s.run.raw] = s
        tally.note(s)
    }

    func ingest(_ s: RunStatus) {
        remember(s)
        let ctx = context()
        onStatus?(s, PresenceCopy.title(s, state: PresenceMapper.appState(s.presence), showTask: ctx.showTask),
                  PresenceCopy.step(s, place: ctx.place, networkLost: ctx.networkLost, ordinal: ctx.stepOrdinal(s)))
        reconcile()
    }

    func placeChanged(_ p: ExecutionPlace) {
        guard p != place else { return }
        place = p
        reconcile()
    }

    func networkChanged(lost: Bool) {
        guard lost != networkLost else { return }
        networkLost = lost
        reconcile()
    }

    /// Settings changed (task line on the Lock Screen, Allow once): rebuild the card now.
    func settingsChanged() { reconcile() }

    /// The scene became active: a request that was refused in the background may go through now, and the card is checked against the journal.
    func sceneBecameActive() {
        if requestFailed { reconcile() }
        Task { await resync() }
    }

    // MARK: two-tap Stop (doc 17 s7.4)

    /// First tap: the card shows "Tap again to stop" at once. Returns a token for `disarmStop`; nil when the run is not on the card or cannot stop.
    /// `status` is the kernel's current one (a cold launch by the intent may reach here before the stream did).
    @discardableResult
    func armStop(_ status: RunStatus) -> Int? {
        guard !status.isFinished else { return nil }
        let run = status.run.raw
        if statuses[run] == nil { remember(status) }
        // Launched in the background by the button: the card on screen is a leftover this process has not adopted yet.
        if activity == nil { adoptOrEndLeftovers() }
        guard shownRun == run || shownRun == nil else { return nil }
        armToken += 1
        armed = (run, armToken)
        reconcile()
        return armToken
    }

    /// The window is over (or the run was stopped). Only the arm with this token is cleared.
    func disarmStop(token: Int) {
        guard armed?.token == token else { return }
        armed = nil
        reconcile()
    }

    var stopArmedRun: String? { armed?.run }

    // MARK: the one decision

    private func context() -> PresenceMapper.Context {
        var c = PresenceMapper.Context()
        c.place = place; c.computerName = computerName(); c.networkLost = networkLost
        c.showTask = settings.showTaskOnLockScreen; c.allowOnceFromLockScreen = settings.allowOnceFromLockScreen
        c.approvalRisk = approvalRisk; c.now = clock()
        c.stopArmedRun = armed?.run
        let t = tally
        c.stepOrdinal = { t.ordinal($0) }
        return c
    }

    func reconcile() {
        let now = clock()
        let list = order.compactMap { statuses[$0] }
        if let sel = PresenceMapper.select(list) {
            drive(PresenceMapper.content(for: sel.shown, others: sel.others, context()), now: now)
        } else {
            finish(now: now)
        }
        prune()
    }

    private func drive(_ st: AgentPresenceAttributes.ContentState, now: Date) {
        guard host.enabled else { return }
        guard let act = activity else { request(st, now: now); return }
        switch coalescer.offer(st, now: now, canHeartbeat: place.canRunLocally) {
        case .none: arm(place.canRunLocally ? coalescer.nextHeartbeat : nil, now: now)
        case .wait(let until): arm(until, now: now)
        case .send(let s, let alert): send(s, alert: alert, on: act, now: now)
        }
    }

    private func content(_ s: AgentPresenceAttributes.ContentState, now: Date) -> ActivityContent<AgentPresenceAttributes.ContentState> {
        // Nothing executes here any more: the card keeps the truth (waiting, "continues when iOS allows") and does not go stale.
        let stale: Date? = place == .suspendedCheckpointed || s.state.isTerminal ? nil : now.addingTimeInterval(Self.staleAfter)
        return ActivityContent(state: s, staleDate: stale, relevanceScore: s.state.relevance)
    }

    private func request(_ st: AgentPresenceAttributes.ContentState, now: Date) {
        // Never a second activity: a card that is only lingering after a finished run goes first.
        if let l = lingering { lingering = nil; perform { await l.end(nil, dismissal: .immediate) } }
        var s = st; s.updatedAt = now
        do {
            let a = try host.request(attributes: AgentPresenceAttributes(startedAt: now), content: content(s, now: now))
            activity = a; shownRun = s.runID; current = s; lastSent = s; requestFailed = false
            trace?("PRESENCE request " + Self.describe(s))
            coalescer.reset(); coalescer.didSend(s, at: now)
            sentCount += 1
            onActivityChanged?()
        } catch {
            // Starting needs the app on screen. Try again when it is.
            requestFailed = true
            trace?("PRESENCE request-refused \(String(describing: error))")
            presenceLog.info("presence request refused: \(String(describing: error), privacy: .public)")
        }
    }

    private func send(_ s0: AgentPresenceAttributes.ContentState, alert: Bool, on act: any PresenceActivity, now: Date) {
        var s = s0; s.updatedAt = now
        coalescer.didSend(s, at: now)
        shownRun = s.runID; current = s; lastSent = s; sentCount += 1
        let c = content(s, now: now)
        let cfg = alert ? Self.alert(for: s) : nil
        trace?("PRESENCE update \(alert ? "alert " : "")" + Self.describe(s))
        perform { await act.update(c, alert: cfg) }
        arm(place.canRunLocally ? coalescer.nextHeartbeat : nil, now: now)
    }

    nonisolated static func describe(_ s: AgentPresenceAttributes.ContentState) -> String {
        "run=\(s.runID) state=\(s.state.rawValue) place=\(s.place.kind.rawValue) step=\"\(s.stepLine)\" progress=\(s.progress.map { "\($0.done)/\($0.total)" } ?? "-") others=\(s.othersCount) armed=\(s.isStopArmed)"
    }

    static func alert(for s: AgentPresenceAttributes.ContentState) -> AlertConfiguration {
        let title = s.taskTitle, body = s.stepLine
        return AlertConfiguration(title: "\(title)", body: "\(body)", sound: .default)
    }

    /// The run the card showed ended and no other run is open.
    private func finish(now: Date) {
        timer?.cancel(); timer = nil
        guard let act = activity else { return }
        activity = nil; current = nil
        coalescer.reset()
        defer { onActivityChanged?() }
        guard let id = shownRun, let f = statuses[id], f.isFinished else {
            perform { await act.end(nil, dismissal: .immediate) }
            shownRun = nil
            return
        }
        var c = context(); c.now = now
        var final = PresenceMapper.content(for: f, others: 0, c)
        final.updatedAt = now
        let stopped = f.step == .finished(.stopped)
        lastSent = final
        trace?("PRESENCE end \(stopped ? "immediate" : "after15m") " + Self.describe(final))
        if stopped {
            perform { await act.end(ActivityContent(state: final, staleDate: nil), dismissal: .immediate) }
        } else {
            lingering = act
            perform { await act.end(ActivityContent(state: final, staleDate: nil), dismissal: .after(now.addingTimeInterval(Self.finishedDismissal))) }
        }
        sentCount += 1
        shownRun = nil
    }

    private func prune() {
        let keep = shownRun
        for id in order where statuses[id]?.isFinished == true && id != keep { statuses[id] = nil; tally.forget(id) }
        order.removeAll { statuses[$0] == nil }
    }

    // MARK: timer

    private func arm(_ at: Date?, now: Date) {
        timer?.cancel(); timer = nil
        guard let at else { return }
        let wait = max(0, at.timeIntervalSince(now))
        timer = Task { [weak self] in
            await self?.sleeper(wait)
            guard !Task.isCancelled else { return }
            self?.reconcile()
        }
    }
}
