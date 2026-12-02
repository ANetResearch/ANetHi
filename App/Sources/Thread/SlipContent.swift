import AVFoundation
import Foundation
import HiCore

/// 条 -> 话轮（§4.1 的渲染表）。chrome-agnostic：只产出语义（`ThreadItem`），没有边框、标签栏、章。
/// 这是 v2 `SlipRegistry` provider 在 v3 里的替代：内容逻辑（审批的风险 / 范围、未配对的诚实文案、任务进度）保留，呈现换成句子。
struct ThreadMapper {
    struct Context {
        var now: Date
        var calendar: Calendar
        var isPaired: Bool
        var vault: Vault
        var localDecisions: [String: ApprovalRecord.State]
        var memoryCount: Int
        var unsaved: Set<String> = []
        var fullText: (String) -> String?
        var canUndoSetting: (_ key: String, _ to: String, _ undone: Bool) -> Bool
    }

    let ctx: Context
    /// 上一次采集的时间（60 s 内的纯文字不再确认）。
    var lastCaptureAt: Date?
    /// 最早一个「限时」行（设置 Undo）失效的秒数；`ThreadModel` 据此安排一次重建。
    var earliestExpiry: TimeInterval?

    init(_ ctx: Context) { self.ctx = ctx }

    // MARK: 工具

    /// 旧版（AVAudioRecorder 时代）的语音记录没有存时长：从音频文件读一次并缓存，避免显示 0:00。
    nonisolated(unsafe) private static var durationCache: [String: TimeInterval] = [:]  // 只在主线程的 rebuild 里访问
    static func duration(_ p: VoicePayload, filesDirectory: URL) -> TimeInterval? {
        if let d = p.duration, d > 0 { return d }
        guard p.state == .ready, let path = p.assetPath else { return p.duration }
        if let d = durationCache[path] { return d }
        guard let f = try? AVAudioFile(forReading: filesDirectory.appendingPathComponent(path)), f.fileFormat.sampleRate > 0 else { return p.duration }
        let d = Double(f.length) / f.fileFormat.sampleRate
        durationCache[path] = d
        return d
    }

    static func clock(_ t: TimeInterval?) -> String {
        guard let t, t >= 0 else { return "0:00" }
        let s = Int(t.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func isOlderThanToday(_ d: Date) -> Bool { !ctx.calendar.isDate(d, inSameDayAs: ctx.now) }

    private func agentName(_ taskID: String) -> String {
        ((try? ctx.vault.task(id: taskID)) ?? nil)?.agent ?? ""
    }

    static func lowercaseFirst(_ s: String) -> String {
        guard let f = s.first, f.isUppercase, s.dropFirst().first?.isUppercase != true else { return s }
        return f.lowercased() + s.dropFirst()
    }

    static func sentences(_ s: String, limit: Int) -> [String] {
        var out: [String] = []
        s.enumerateSubstrings(in: s.startIndex..<s.endIndex, options: [.bySentences]) { sub, _, _, stop in
            if let t = sub?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { out.append(t) }
            if out.count >= limit { stop = true }
        }
        return out
    }

    static func ocrSnippet(_ body: String) -> String {
        let parts = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let joined = parts.prefix(3).joined(separator: ", ")
        return joined.count > 90 ? String(joined.prefix(90)) + "…" : joined
    }

    // MARK: 一条 -> 若干行

    mutating func rows(for e: StreamEntry) -> [ThreadItem] {
        switch e {
        case .dayBreak, .hidden: return []
        case .cluster(let c): return c.members.flatMap { rows(for: .slip($0)) }
        case .line(let l): return line(l)
        case .slip(let s): return slip(s)
        case .summary(let s): return summary(s)
        case .undo(let u):
            let hi = HiBody(lines: [.key("delete.done")], actions: [HiAction("action.undo", .undoDelete(u.targetID))])
            return [ThreadItem(id: u.id, entryID: nil, at: u.at, content: .hi(hi))]
        }
    }

    // MARK: 文字 / 粘贴

    private mutating func line(_ l: NoteLineModel) -> [ThreadItem] {
        let isPaste = l.text.count >= 600 || l.isTruncated
        var out: [ThreadItem] = []
        var you = YouBody(text: l.text, truncated: l.isTruncated, lineCount: l.lineCount)
        if isPaste {
            let n = l.isTruncated ? (ctx.fullText(l.id)?.count ?? l.text.count) : l.text.count
            you.lineCount = max(you.lineCount, 4)
            out.append(item(l.id, l.at, .you(you), pinned: l.pinned, landing: .send))
            out.append(hi(l.id + "#hi", l.at, HiBody(lines: [.key("kept.paste", .int(n))])))
            lastCaptureAt = l.at
            return out
        }
        out.append(item(l.id, l.at, .you(you), pinned: l.pinned, landing: .send))
        if l.save == .notSaved || ctx.unsaved.contains(l.id) {
            out.append(hi(l.id + "#hi", l.at, HiBody(lines: [.key("err.save")], actions: [HiAction("err.again", .retrySave(l.id))]), substantive: true))
        } else if let last = lastCaptureAt, l.at.timeIntervalSince(last) <= 60 {
            // 60 s 内连续输入：安静地保存，话轮本身就是确认。
        } else {
            out.append(hi(l.id + "#hi", l.at, HiBody(lines: [.key("kept.text")])))
        }
        lastCaptureAt = l.at
        return out
    }

    // MARK: 结构化条

    private mutating func slip(_ s: SlipModel) -> [ThreadItem] {
        switch s.payload {
        case .voice(let p): return voice(s, p)
        case .media(let p): return media(s, p)
        case .link(let p): return link(s, p)
        case .showAndTell(let p): return tell(s, p)
        case .file(let p): return file(s, p)
        case .ask(let p): return ask(s, p)
        case .task(let p): return task(s, p)
        case .approve(let p): return approval(s, p)
        case .result(let p): return result(s, p)
        case .setting(let p): return setting(s, p)
        case .mark(let m): return mark(s, m)
        case .dayNote: return []
        }
    }

    private mutating func voice(_ s: SlipModel, _ p: VoicePayload) -> [ThreadItem] {
        let info = VoiceInfo(state: p.state, duration: Self.duration(p, filesDirectory: ctx.vault.filesDirectory), assetPath: p.assetPath)
        switch p.state {
        case .live: return []
        case .transcribing:
            let you = YouBody(media: .voice(info), caption: [.sentence(.key("voice.writing"))])
            lastCaptureAt = s.at
            return [item(s.id, s.at, .you(you), pinned: s.pinned, landing: .capture)]
        case .failed:
            var you = YouBody(media: .voice(info), caption: [.sentence(.key("voice.fail"))], failed: true)
            you.text = nil
            lastCaptureAt = s.at
            var it = item(s.id, s.at, .you(you), pinned: s.pinned, landing: .capture)
            it.id = s.id
            let retry = hi(s.id + "#hi", s.at, HiBody(lines: [], actions: [HiAction("voice.retry", .retryVoice(s.id))]), substantive: true)
            return [it, retry]
        case .ready:
            let text = s.body ?? ""
            let you = YouBody(text: text.isEmpty ? nil : text, truncated: text.hasSuffix("…"), lineCount: text.split(separator: "\n").count, media: .voice(info))
            var lines: [HiSentence] = [.key("kept.voice", .text(Self.clock(info.duration)))]
            if let t = s.annotations.first(where: { $0.kind == .title }), !t.text.isEmpty {
                let title = (s.title ?? t.text).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { lines.append(.key("kept.title", .text(title))) }
            }
            var caps: [ThreadCaption] = []
            if let fix = s.annotations.first(where: { $0.kind == .info && $0.text.hasPrefix("fixed:") }), let n = Int(fix.text.dropFirst(6)) {
                caps.append(.sentence(.key("voice.fixed", .int(n))))
            }
            lastCaptureAt = s.at
            return [item(s.id, s.at, .you(you), pinned: s.pinned, landing: .capture),
                    hi(s.id + "#hi", s.at, HiBody(lines: lines, captions: caps))]
        }
    }

    private mutating func media(_ s: SlipModel, _ p: MediaPayload) -> [ThreadItem] {
        let isShot = s.kind == .shot
        var cap: [ThreadCaption] = []
        if let app = p.sourceApp, !app.isEmpty { cap.append(.verbatim(app)) }
        if isOlderThanToday(s.at) { cap.append(.time(s.at)) }
        let you = YouBody(media: .thumb(ThumbRef(id: s.id, path: p.assetPath, entryID: s.id)), caption: cap)
        lastCaptureAt = s.at
        var out = [item(s.id, s.at, .you(you), pinned: s.pinned, landing: .capture)]
        guard !p.processing else { return out }
        var lines: [HiSentence] = [.key(isShot ? "kept.shot" : "kept.photo")]
        if isShot, let b = s.body, !b.isEmpty, !p.noText { lines.append(.key("shot.says", .text(Self.ocrSnippet(b)))) }
        out.append(hi(s.id + "#hi", s.at, HiBody(lines: lines)))
        return out
    }

    private mutating func link(_ s: SlipModel, _ p: LinkPayload) -> [ThreadItem] {
        var you = YouBody(text: s.title ?? p.host)
        you.host = p.host
        var lines: [HiSentence] = [.key("kept.link", .text(p.host))]
        if let b = s.body, !b.isEmpty { lines.append(.text(Self.sentences(b, limit: 1).first ?? b)) }
        lastCaptureAt = s.at
        return [item(s.id, s.at, .you(you), pinned: s.pinned, landing: .capture), hi(s.id + "#hi", s.at, HiBody(lines: lines))]
    }

    private mutating func tell(_ s: SlipModel, _ p: TellPayload) -> [ThreadItem] {
        if p.state == .live { return [] }
        let frames = p.keyframePaths.prefix(3).enumerated().map { ThumbRef(id: s.id + "#\($0.offset)", path: $0.element, entryID: s.id) }
        let cap: [ThreadCaption] = [.mono("Show & Tell · " + Self.clock(p.duration))]
        let you = YouBody(media: .frames(Array(frames)), caption: cap)
        lastCaptureAt = s.at
        var out = [item(s.id, s.at, .you(you), pinned: s.pinned, landing: .capture)]
        if p.state == .processing { return out }
        var lines: [HiSentence] = [.key("tell.done", .text(Self.clock(p.duration)))]
        let body = ctx.fullText(s.id) ?? s.body ?? ""
        lines += Self.sentences(body, limit: 3).map(HiSentence.text)
        var b = HiBody(lines: lines)
        if !body.isEmpty { b.transcript = body }
        out.append(hi(s.id + "#hi", s.at, b, substantive: true))
        return out
    }

    private mutating func file(_ s: SlipModel, _ p: FilePayload) -> [ThreadItem] {
        let you = YouBody(text: p.name, caption: [.mono(NoteFormat.bytes(p.bytes))])
        lastCaptureAt = s.at
        return [item(s.id, s.at, .you(you), pinned: s.pinned, landing: .capture), hi(s.id + "#hi", s.at, HiBody(lines: [.key("kept.text")]))]
    }

    // MARK: Ask

    private mutating func ask(_ s: SlipModel, _ p: AskPayload) -> [ThreadItem] {
        if p.supersededBy != nil { return [] }
        let you = YouBody(text: p.question, lineCount: 1)
        let titles = p.citations.filter { !$0.deleted && !$0.title.isEmpty }.prefix(3).map(\.title)
        let body = AskBody(id: s.id, question: p.question, answer: ctx.fullText(s.id) ?? s.body ?? "", state: p.state, failure: p.failure,
                           cites: p.citations, from: p.rangeFrom, to: p.rangeTo, used: p.used, redacted: p.redacted, model: p.model,
                           searched: ctx.memoryCount, localTitles: Array(titles))
        var hiBody = HiBody(kind: .ask(body))
        switch p.state {
        case .failed:
            if p.failure == AskFailure.noModel.rawValue {
                hiBody.lines = [.key("ask.cloudoff")]
                hiBody.actions = [HiAction("action.turnon", .turnOnCloud), HiAction("perm.not", secondary: true, underlined: false, .none)]
            } else if p.failure == AskFailure.offline.rawValue {
                hiBody.lines = [.key("ask.offline")]
                hiBody.actions = [HiAction("action.retry", .retryAsk(s.id))]
            } else {
                hiBody.lines = [.key("ask.err")]
                hiBody.actions = [HiAction("action.retry", .retryAsk(s.id))]
            }
        case .local:
            hiBody.lines = [.key("ask.offline")] + titles.map(HiSentence.text)
            hiBody.stacked = true
            hiBody.actions = [HiAction("action.retry", .retryAsk(s.id))]
        case .done where p.citations.isEmpty && body.answer.isEmpty:
            hiBody.lines = [.key("ask.none")]
            hiBody.captions = [.sentence(.key("ask.searched", .int(ctx.memoryCount)))]
            hiBody.actions = [HiAction("ask.nomem", .askWithoutMemory(s.id)), HiAction("ask.search", .openMemory)]
        default: break
        }
        return [item(s.id, s.at, .you(you), pinned: s.pinned, landing: .send),
                hi(s.id + "#hi", s.at, hiBody, substantive: true, unread: s.unread)]
    }

    // MARK: 任务

    private mutating func task(_ s: SlipModel, _ p: TaskPayload) -> [ThreadItem] {
        let agent = p.agent ?? ""
        let agentOrAny: HiSentence.Arg = .text(agent.isEmpty ? V3.thread("agent.any") : agent)
        let title = s.title ?? ""
        let you = YouBody(text: title)
        func youRow() -> ThreadItem { item(s.id, s.at, .you(you), pinned: s.pinned, landing: .send) }
        let hiID = s.id + "#hi"
        switch p.state {
        case .draft, .queued:
            if !ctx.isPaired {
                let b = HiBody(lines: [.key("task.queued")], captions: [.sentence(.key("task.queued.cap", agentOrAny))],
                               actions: [HiAction("pair.now", .pairNow)])
                return [youRow(), hi(hiID, s.at, b, substantive: true, pending: true)]
            }
            if p.state == .draft {
                let b = HiBody(lines: [.key("task.draft", agentOrAny)],
                               captions: [.sentence(.key("task.caption", agentOrAny, .text(trustName(p.trust))))],
                               actions: [HiAction("task.send", .sendTask(s.id)), HiAction("task.edit", secondary: true, underlined: false, .editTask(s.id))])
                return [youRow(), hi(hiID, s.at, b, substantive: true, pending: true)]
            }
            let n = max(1, ctx.vaultQueuedCount())
            let b = HiBody(lines: [.key("task.paired", .int(n))],
                           actions: [HiAction("task.sendall", .sendAllQueued), HiAction("wait.review", secondary: true, underlined: false, .openTasks)])
            return [youRow(), hi(hiID, s.at, b, substantive: true, pending: true)]
        case .sent:
            return [youRow(), hi(hiID, s.at, HiBody(lines: [.key("task.sending")]), substantive: true)]
        case .running:
            let steps = p.steps
            let total = max(1, steps.count)
            let idx = steps.firstIndex { $0.state == .running || $0.state == .waiting } ?? max(0, steps.count - 1)
            var b = HiBody()
            if steps.isEmpty { b.lines = [.key("task.working")] }
            else { b.lines = [.key("task.progress", .int(idx + 1), .int(total), .text(Self.lowercaseFirst(steps[idx].title)))] }
            if steps.count > 1 { b.transcript = steps.map { $0.title }.joined(separator: "\n"); b.transcriptKey = "task.steps" }
            return [youRow(), hi(hiID, s.at, b, substantive: true)]
        case .done:
            var lines: [HiSentence] = [.key("task.done", .text(title))]
            var actions: [HiAction] = []
            if let rid = p.resultMemoryID, let m = (try? ctx.vault.get(id: rid)) ?? nil {
                let text = (m.userText ?? m.contentText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { lines.append(.text(Self.sentences(text, limit: 2).joined(separator: " "))) }
                actions = [HiAction("task.open", .openResult(rid))]
            }
            return [hi(hiID, s.at, HiBody(lines: lines, actions: actions), substantive: true, unread: s.unread)]
        case .failed:
            let reason = steps(p).first { $0.state == .failed }?.title
            let line: HiSentence = reason.map { .key("task.failed", .text(agent.isEmpty ? V3.thread("agent.any") : agent), .text(Self.lowercaseFirst($0))) }
                ?? .key("task.failed.generic", .text(agent.isEmpty ? V3.thread("agent.any") : agent))
            let b = HiBody(lines: [line], actions: [HiAction("err.again", .retryTask(s.id)), HiAction("err.dismiss", secondary: true, underlined: false, .dismissTask(s.id))])
            return [youRow(), hi(hiID, s.at, b, substantive: true, unread: s.unread)]
        case .cancelled:
            return []
        }
    }

    private func steps(_ p: TaskPayload) -> [TaskStep] { p.steps }

    private func trustName(_ level: Int) -> String { V3.thread("trust.t\(min(3, max(0, level)))") }

    // MARK: 审批

    private mutating func approval(_ s: SlipModel, _ p: ApprovalPayload) -> [ThreadItem] {
        let info = ((try? ctx.vault.approval(id: p.approvalID)) ?? nil).map { ApprovalPayloadInfo.decode($0.payload) } ?? ApprovalPayloadInfo()
        let agent = agentName(p.taskID)
        let state = ctx.localDecisions[s.id] ?? p.state
        let name = agent.isEmpty ? V3.thread("agent.any") : agent
        let body = ApprovalBody(id: s.id, taskID: p.taskID, agent: name, summary: s.title ?? "", detail: info.detail, reason: info.reason, risk: p.risk,
                                isHigh: ApprovalPolicy.requiresHold(risk: p.risk, kind: p.kind), isRaw: p.kind == .p0raw, state: state, expiresAt: p.expiresAt)
        switch state {
        case .waiting:
            return [hi(s.id, s.at, HiBody(kind: .approval(body)), substantive: true, pending: true, unread: s.unread)]
        case .allowed:
            return [hi(s.id, s.at, HiBody(lines: [.key("appr.allowed")], settled: true), substantive: true)]
        case .denied:
            return [hi(s.id, s.at, HiBody(lines: [.key("appr.denied")], settled: true), substantive: true)]
        case .expired:
            return [hi(s.id, s.at, HiBody(lines: [.key("appr.timeout", .text(name))], settled: true), substantive: true)]
        }
    }

    // MARK: 结果 / 设置 / 权限 / 引导

    private mutating func result(_ s: SlipModel, _ p: ResultPayload) -> [ThreadItem] {
        var b = HiBody(lines: [.text(s.body ?? s.title ?? "")])
        if let a = p.agent, !a.isEmpty { b.captions = [.sentence(.key("result.from", .text(a)))] }
        return [hi(s.id, s.at, b, substantive: true, unread: s.unread)]
    }

    private mutating func setting(_ s: SlipModel, _ p: SettingPayload) -> [ThreadItem] {
        var b = HiBody()
        if p.key == "cloudAsk", p.to == "off" || p.to == "on" {
            b.lines = [.key(p.to == "off" ? "set.cloud.off" : "set.cloud.on")]
        } else {
            b.lines = [.key("set.done", .text(SettingKeyNames.title(p.key)), .text(SettingKeyNames.value(p.key, p.to)))]
        }
        let elapsed = ctx.now.timeIntervalSince(s.at)
        let fresh = elapsed < 8
        if fresh { earliestExpiry = min(earliestExpiry ?? .infinity, 8 - elapsed) }
        if fresh, !p.undone, ctx.canUndoSetting(p.key, p.to, p.undone) {
            b.actions = [HiAction("action.undo", .undoSetting(eventID: s.id, key: p.key, from: p.from, to: p.to))]
        }
        return [hi(s.id, s.at, b)]
    }

    private mutating func mark(_ s: SlipModel, _ m: MarkPayload) -> [ThreadItem] {
        switch s.kind {
        case .permission:
            switch (m.key, m.state) {
            case ("mic", "needed"):
                let b = HiBody(lines: [.key("perm.mic")], captions: [.sentence(.key("perm.mic.sub"))],
                               actions: [HiAction("perm.allow", .permAllow(m.key)), HiAction("perm.not", secondary: true, underlined: false, .permNotNow(m.key))])
                return [hi(s.id, s.at, b, substantive: true, pending: true)]
            case ("mic", "denied"):
                return [hi(s.id, s.at, HiBody(lines: [.key("perm.mic.denied")], actions: [HiAction("perm.open", .openSettings)]), substantive: true)]
            case ("mic", _):
                return [hi(s.id, s.at, HiBody(lines: [.key("perm.on")], settled: true))]
            case ("notifications", "needed"):
                let b = HiBody(lines: [.key("perm.notif")], actions: [HiAction("perm.allow", .permAllow(m.key)), HiAction("perm.not", secondary: true, underlined: false, .permNotNow(m.key))])
                return [hi(s.id, s.at, b, substantive: true, pending: true)]
            case ("photos", "needed"):
                let b = HiBody(lines: [.key("perm.shots")], actions: [HiAction("perm.allow", .permAllow(m.key)), HiAction("perm.not", secondary: true, underlined: false, .permNotNow(m.key))])
                return [hi(s.id, s.at, b, substantive: true, pending: true)]
            case (_, "denied"):
                return [hi(s.id, s.at, HiBody(lines: [.text(m.key.capitalized)], actions: [HiAction("perm.open", .openSettings)]), substantive: true)]
            default:
                return []
            }
        case .setup:
            switch m.key {
            case "pair":
                let b = HiBody(lines: [.key("pair.not")], actions: [HiAction("pair.now", .pairNow)])
                return [hi(s.id, s.at, b, substantive: true, pending: m.state == "now")]
            case "step1": return m.state == "done" ? [] : [hi(s.id, s.at, HiBody(lines: [.key("setup.try")]), substantive: true)]
            case "step2": return m.state == "done" ? [] : [hi(s.id, s.at, HiBody(lines: [.key("setup.cloud")]), substantive: true)]
            case "step3": return m.state == "done" ? [] : [hi(s.id, s.at, HiBody(lines: [.key("setup.faster")]), substantive: true)]
            default: return []
            }
        default: return []
        }
    }

    // MARK: 截图汇总

    private mutating func summary(_ s: SummaryRow) -> [ThreadItem] {
        let refs: [ThumbRef] = s.memoryIDs.prefix(4).map { id in
            let m = (try? ctx.vault.get(id: id)) ?? nil
            let path = (m?.assets.first { $0.role == .thumbnail } ?? m?.assets.first { $0.role == .original })?.path
            return ThumbRef(id: id, path: path, entryID: id)
        }
        return burstRows(id: s.id, at: s.at, refs: refs, count: s.count, dups: s.duplicates)
    }

    mutating func burstRows(id: String, at: Date, refs: [ThumbRef], count: Int, dups: Int) -> [ThreadItem] {
        let you = YouBody(media: .grid(refs), caption: [.sentence(.key("shots.caption", .int(count)))])
        lastCaptureAt = at
        let line: HiSentence = dups > 0 ? .key("kept.shots", .int(count), .int(dups)) : .key("kept.shots.clean", .int(count))
        return [item(id, at, .you(you), landing: .capture), hi(id + "#hi", at, HiBody(lines: [line]))]
    }

    // MARK: 构造

    private func item(_ id: String, _ at: Date, _ c: ThreadItem.Content, pinned: Bool = false, landing: ThreadItem.Landing = .none) -> ThreadItem {
        ThreadItem(id: id, entryID: id, at: at, content: c, pinned: pinned, landing: landing)
    }

    private func hi(_ id: String, _ at: Date, _ b: HiBody, substantive: Bool = false, pending: Bool = false, unread: Bool = false) -> ThreadItem {
        var it = ThreadItem(id: id, entryID: id.hasSuffix("#hi") ? String(id.dropLast(3)) : id, at: at, content: .hi(b))
        it.substantive = substantive || pending
        it.pending = pending
        it.unread = unread
        return it
    }
}

extension ThreadMapper.Context {
    func vaultQueuedCount() -> Int { ((try? vault.tasks(states: [.queued])) ?? []).count }
}

/// 设置键的显示名（沿用 v2 `SettingKey`）。
enum SettingKeyNames {
    static func title(_ raw: String) -> String { SettingKey(rawValue: raw)?.title ?? raw }
    static func value(_ raw: String, _ v: String) -> String { SettingKey(rawValue: raw)?.valueName(v) ?? v }
}
