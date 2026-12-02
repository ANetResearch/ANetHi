import Foundation
import HiCore
import HiDesign
import Observation
import SwiftUI

/// 记忆化的线程视图模型：`[StreamEntry]` -> `[ThreadItem]`（含日标记、周摘要、年龄档位）。
/// **绝不在 `body` 里重算**：只在输入变化时（`withObservationTracking`）合并到下一个 runloop 重建一次。
/// 年龄档位只在话轮列表变化时更新（P6）；聆听期间冻结（§5.3）。
@MainActor @Observable
final class ThreadModel {
    private(set) var items: [ThreadItem] = []
    /// 等待行用：等你决定的审批（P8：和线程里是同一条记录）。
    private(set) var waiting: [ApprovalBody] = []
    private(set) var isEmptyPage = true
    private(set) var lastTurnID: String?
    /// 构建计数（测试 / 性能验收：`body` 里不应增长）。
    private(set) var buildCount = 0

    unowned let session: NoteSession
    var state: ThreadState { session.thread }
    var flatten = false { didSet { if flatten != oldValue { rebuild() } } }

    @ObservationIgnored private var knownIDs: Set<String> = []
    @ObservationIgnored private var initialized = false
    @ObservationIgnored private var rebuildQueued = false
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var lastCaptureCount: Int?

    init(session: NoteSession) {
        self.session = session
        session.store.style = .conversation
        observe()
        rebuild()
    }

    // MARK: 观察

    private func observe() {
        withObservationTracking {
            _ = session.entries
            _ = session.isLoaded
            _ = session.greeting
            _ = session.isPaired
            _ = session.isListening
            _ = session.waiting.count
            _ = state.localDecisions
            _ = state.expandedDigests
            _ = state.greetingOverride
            _ = state.extras
            _ = state.debugUnsaved
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.queueRebuild()
                self.observe()
            }
        }
    }

    private func queueRebuild() {
        guard !rebuildQueued else { return }
        rebuildQueued = true
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.rebuildQueued = false
            self.rebuild()
        }
    }

    // MARK: 构建

    func rebuild() {
        guard session.isLoaded else { return }
        // 聆听期间线程是冻结快照：不重排。
        if session.isListening, initialized { return }
        buildCount += 1
        let now = session.now
        let cal = session.calendar
        let store = session.store
        let hub = session.hub
        let isFixture = session.isFixture
        let ctx = ThreadMapper.Context(
            now: now, calendar: cal, isPaired: session.isPaired, vault: store.vault, localDecisions: state.localDecisions,
            memoryCount: (try? store.vault.count()) ?? 0, unsaved: state.debugUnsaved, fullText: { store.fullText($0) },
            canUndoSetting: { key, to, undone in isFixture ? !undone : SettingsLedger.shared.canUndo(key: key, to: to, undone: undone) })
        var mapper = ThreadMapper(ctx)

        // 1. 切成「近期原样 + 旧周摘要」。
        let parts = DigestBuilder.split(session.entries, now: now, calendar: cal)
        var raw: [ThreadItem] = []
        var recentBatch: [(StreamEntry, Bool)] = []
        func flushBatch() {
            raw += rows(from: recentBatch, mapper: &mapper)
            recentBatch = []
        }
        for p in parts {
            switch p {
            case .recent(let e): recentBatch.append((e, false))
            case .week(let d, let entries):
                flushBatch()
                let open = state.expandedDigests.contains(d.id)
                var it = ThreadItem(id: d.id, entryID: nil, at: d.weekStart, content: .digest(d, expanded: open))
                it.isOld = true
                raw.append(it)
                if open { recentBatch = entries.map { ($0, true) }; flushBatch() }
            }
        }
        flushBatch()
        let realCount = raw.filter { $0.entryID != nil && $0.speaker == .you }.count

        // 2. 等待中的审批：> 3 个话轮之前的，原位变成 `Moved down while waiting.`，并在底部重新出现。
        var reinsert: [ThreadItem] = []
        let turnIdx = raw.indices.filter { raw[$0].isTurn }
        for (rank, idx) in turnIdx.reversed().enumerated() {
            guard case .hi(var b) = raw[idx].content, case .approval(let a) = b.kind, a.state == .waiting, rank >= 3 else { continue }
            var again = raw[idx]
            again.id = a.id + "#wait"
            again.at = now
            reinsert.append(again)
            b = HiBody(lines: [.key("appr.moved")], settled: true)
            raw[idx].content = .hi(b)
            raw[idx].pending = false
            raw[idx].substantive = false
        }

        // 3. 问候 / 临时行。
        var greeting = currentGreeting()
        // 低风险待办已经以话轮的形式（Allow / Not now）在页面上：不再用 "One thing needs a yes" 问候 + Review 重复一遍。
        if let g = greeting, g.action == .review, !session.waiting.contains(where: { $0.risk >= 2 }) { greeting = nil }
        // 评审：线程是活的（最近 12 小时内有记录）时，不再在话轮下面立一个大问候；最新一轮自己当 hero。
        if let g = greeting, g.action == .none, g.captionKey == nil, !g.isFirstRun,
           let newest = raw.last(where: { $0.entryID != nil })?.at, now.timeIntervalSince(newest) <= 12 * 3600 {
            greeting = nil
        }
        var tail: [ThreadItem] = []
        if let g = greeting {
            if state.greetingAt == nil { state.greetingAt = now }
            let isDisplay = g.isFirstRun || (realCount == 0 && raw.isEmpty)
            var body = HiBody(kind: .greeting(GreetingBody(captionKey: g.captionKey, action: g.action, isDisplay: isDisplay, isFirstRun: g.isFirstRun)),
                              lines: [HiSentence(g)])
            if let c = g.captionKey { body.captions = [.sentence(.key(c))] }
            switch g.action {
            case .review: body.actions = [HiAction("wait.review", .review)]
            case .pairNow: body.actions = [HiAction("pair.now", .pairNow)]
            case .switchToChinese: body.actions = [HiAction("first.zh", .switchLanguage)]
            case .none: break
            }
            var it = ThreadItem(id: "greeting", entryID: nil, at: state.greetingAt ?? now, content: .hi(body))
            it.substantive = true
            tail.append(it)
        } else if raw.isEmpty {
            let g = GreetingPolicy.Greeting(key: "hero.empty")
            let body = HiBody(kind: .greeting(GreetingBody(captionKey: nil, action: .none, isDisplay: true, isFirstRun: false)), lines: [HiSentence(g)])
            var it = ThreadItem(id: "greeting", entryID: nil, at: now, content: .hi(body))
            it.substantive = true
            tail.append(it)
        }
        for x in state.extras {
            var it = ThreadItem(id: x.id, entryID: nil, at: x.at, content: .hi(HiBody(lines: [.key(x.key)])))
            it.substantive = false
            tail.append(it)
        }
        // 位置：按时间插入，使问候之后到达的话轮排在它后面；待办重新出现在问候之前（问候是 Hi 的第一句，待办是最新话轮）。
        var all = raw
        for t in tail.sorted(by: { $0.at < $1.at }) {
            let pos = all.firstIndex { $0.entryID != nil && $0.at > t.at } ?? all.count
            all.insert(t, at: pos)
        }
        let reins = reinsert.sorted { $0.at < $1.at }
        if let gi = all.firstIndex(where: { $0.id == "greeting" }) { all.insert(contentsOf: reins, at: gi) } else { all.append(contentsOf: reins) }
        isEmptyPage = raw.isEmpty
        // 光秃秃的 `Kept.` 只在它是最新一句时有意义；历史里每行后面都跟一个 `Kept.` 只是噪音（负责人评审：重复、空洞）。
        if let lastTurnIdx = all.lastIndex(where: { $0.isTurn }) {
            all = all.enumerated().filter { i, it in
                guard i != lastTurnIdx, case .hi(let b) = it.content, case .line = b.kind else { return true }
                return !(b.lines == [HiSentence.key("kept.text")] && b.captions.isEmpty && b.actions.isEmpty)
            }.map(\.element)
        }

        // 4. 日标记。
        var withDays: [ThreadItem] = []
        var lastDay: Date?
        for it in all {
            if case .digest = it.content { lastDay = nil; withDays.append(it); continue }
            if it.entryID != nil, !it.id.hasSuffix("#wait") {
                let d = cal.startOfDay(for: it.at)
                if d != lastDay {
                    var m = ThreadItem(id: "m_" + StreamProjector.dayID(d, cal), entryID: nil, at: d, content: .day(d))
                    m.isOld = it.isOld
                    withDays.append(m)
                    lastDay = d
                }
            }
            withDays.append(it)
        }

        // 5. 年龄档位（只在列表变化时重算；视图不会在滚动时改字号 / 墨色）。
        let twelveHours: TimeInterval = 12 * 3600
        // 最后一个话轮是 Hi 的确认语（`Kept.`）时，它就是这一页的最新一句：升为 hero（评审决定，偏离 P1 的“确认语不占 hero”）。
        let lastTurn = withDays.last { $0.isTurn }
        let promoteLast: String? = {
            guard let l = lastTurn, case .hi(let b) = l.content, case .line = b.kind, !l.substantive, !l.isOld, !l.pending, l.entryID != nil else { return nil }
            return l.id
        }()
        let inputs: [TierInput] = withDays.compactMap { it in
            switch it.content {
            case .you: return TierInput(id: it.id, speaker: .you)
            case .hi:
                return TierInput(id: it.id, speaker: .hi, substantive: it.substantive || it.id == promoteLast, pending: it.pending,
                                 heroEligible: !it.isOld && now.timeIntervalSince(it.at) <= twelveHours)
            default: return nil
            }
        }
        let tiers = ThreadTiers.assign(inputs, flatten: flatten)
        for i in withDays.indices where withDays[i].isTurn { if let t = tiers[withDays[i].id] { withDays[i].tier = t } }

        // 6. 间距。
        var prev: ThreadItem?
        for i in withDays.indices {
            withDays[i].gapBefore = Self.gap(prev, withDays[i], next: i + 1 < withDays.count ? withDays[i + 1] : nil)
            prev = withDays[i]
        }

        // 7. 新到的行：显现 / 落位。
        trackArrivals(withDays)

        // 8. 等待列表（P8）。
        let live = session.waiting
        var list: [ApprovalBody] = []
        for p in live where p.kind == .approval {
            if let e = session.entry(p.id), case .slip(let s) = e, case .approve = s.payload {
                for r in mapper.rows(for: e) { if case .hi(let b) = r.content, case .approval(let a) = b.kind, a.state == .waiting { list.append(a) } }
            }
        }
        waiting = list

        items = withDays
        lastTurnID = withDays.last { $0.isTurn }?.id
        detectFirstUse(captureCount: realCount)
        scheduleExpiry(mapper.earliestExpiry)
        _ = hub
    }

    // MARK: 转换

    private func rows(from batch: [(StreamEntry, Bool)], mapper: inout ThreadMapper) -> [ThreadItem] {
        let units = batch.filter { u in
            switch u.0 { case .dayBreak, .hidden: false; default: true }
        }
        var out: [ThreadItem] = []
        var i = 0
        func shot(_ u: (StreamEntry, Bool)) -> SlipModel? {
            guard !u.1, case .slip(let s) = u.0, s.kind == .shot, !s.pinned, s.stamp != .live, s.stamp != .failed,
                  case .media(let m) = s.payload, !m.processing else { return nil }
            return s
        }
        while i < units.count {
            if let first = shot(units[i]) {
                var group = [first]
                var j = i + 1
                while j < units.count, let s = shot(units[j]), s.at.timeIntervalSince(group.last!.at) <= 60 { group.append(s); j += 1 }
                if group.count >= 3 {
                    let refs: [ThumbRef] = group.prefix(4).map { s in
                        if case .media(let m) = s.payload { return ThumbRef(id: s.id, path: m.assetPath, entryID: s.id) }
                        return ThumbRef(id: s.id, path: nil, entryID: s.id)
                    }
                    let dups = group.filter { $0.stamp == .dup }.count
                    var rs = mapper.burstRows(id: "burst_" + first.id, at: first.at, refs: refs, count: group.count, dups: dups)
                    for k in rs.indices { rs[k].entryID = first.id }
                    out += rs
                    i = j
                    continue
                }
            }
            var rs = mapper.rows(for: units[i].0)
            if units[i].1 { for k in rs.indices { rs[k].isOld = true } }
            out += rs
            i += 1
        }
        return out
    }

    private func currentGreeting() -> GreetingPolicy.Greeting? {
        switch state.greetingOverride {
        case .auto: session.greeting
        case .none: nil
        case .force(let g): g
        }
    }

    static func gap(_ prev: ThreadItem?, _ it: ThreadItem, next: ThreadItem?) -> CGFloat {
        guard let prev else { return 0 }
        switch (prev.content, it.content) {
        case (_, .day): return ConversationTokens.dayBefore
        case (.day, _): return ConversationTokens.dayAfter
        case (.digest, .digest): return ConversationTokens.digestBetween
        case (_, .digest): return ConversationTokens.digestBefore
        case (.digest, _): return ConversationTokens.digestBefore
        default:
            return prev.speaker == it.speaker ? 20 : ConversationTokens.turnGap
        }
    }

    // MARK: 新到的行

    private func trackArrivals(_ list: [ThreadItem]) {
        let ids = Set(list.filter(\.isTurn).map(\.id))
        defer { knownIDs = knownIDs.union(ids); initialized = true }
        let fresh = initialized ? ids.subtracting(knownIDs) : (ids.contains("greeting") ? ["greeting"] : [])
        guard !fresh.isEmpty else { return }
        for it in list where fresh.contains(it.id) {
            if case .hi = it.content { state.revealPending.insert(it.id) }
            if initialized, it.landing != .none { state.landing.insert(it.id) }
        }
        let landed = fresh
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            self?.state.landing.subtract(landed)
        }
    }

    func isStreaming(_ id: String) -> Bool {
        guard let it = items.first(where: { $0.id == id }), case .hi(let b) = it.content, case .ask(let a) = b.kind else { return false }
        return a.state == .streaming || a.state == .searching
    }

    // MARK: 第一次使用的提示

    private func detectFirstUse(captureCount: Int) {
        defer { lastCaptureCount = captureCount }
        guard let prev = lastCaptureCount, captureCount > prev else { return }
        if prev == 0, captureCount >= 1, !state.shownTips.contains("first.after") {
            state.shownTips.insert("first.after")
            state.extras.append(.init(id: "extra_first", at: session.now.addingTimeInterval(0.5), key: "first.after"))
        } else if prev < 3, captureCount >= 3, !state.shownTips.contains("tip.tap"), !HiSharedDefaults.store.bool(forKey: "ui.tipTapShown") {
            state.shownTips.insert("tip.tap")
            HiSharedDefaults.store.set(true, forKey: "ui.tipTapShown")
            state.extras.append(.init(id: "extra_tip", at: session.now.addingTimeInterval(0.5), key: "tip.tap"))
        }
    }

    // MARK: 过期（撤销行消失）

    private func scheduleExpiry(_ seconds: TimeInterval?) {
        expiryTask?.cancel()
        guard let s = seconds, s > 0, s < 60 else { return }
        expiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(s + 0.1))
            guard !Task.isCancelled else { return }
            self?.rebuild()
        }
    }

    // MARK: 查询

    func item(_ id: String) -> ThreadItem? { items.first { $0.id == id } }
    var highWaiting: ApprovalBody? { waiting.first { $0.isHigh } }
}
