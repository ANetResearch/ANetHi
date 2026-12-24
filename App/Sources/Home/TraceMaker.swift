import Foundation
import HiCore

/// 流里的条 -> Trace 一行（规格 4.3 / 4.5）。Trace = 流里最新的、有意义的一条（合并同类回执）。
/// 不在这里的（日标记、设置变更、等待中的审批、进行中的任务、取消的任务）= Home 上不出现。
enum TraceMaker {
    @MainActor static func latest(_ entries: [StreamEntry], session: NoteSession) -> TraceItem? {
        var picked: [TraceItem] = []
        for e in entries.reversed() {
            if let t = item(for: e, session: session) { picked.append(t) }
            if picked.count >= 8 { break }
        }
        guard var acc = picked.reversed().first.map({ $0 }) else { return nil }
        for next in picked.reversed().dropFirst() {
            acc = TraceFormatter.coalesce(previous: acc, new: next) ?? next
        }
        return acc
    }

    @MainActor static func item(for e: StreamEntry, session: NoteSession) -> TraceItem? {
        switch e {
        case .line(let l):
            return kept(l)
        case .cluster(let c):
            let n = c.members.count
            let first = c.members.first?.id
            switch c.kind {
            case .shot: return TraceItem(id: c.id, entryID: first, glyph: .screenshot, text: .home("trace.kept.shots", .int(n)), at: c.to, count: n, mergedIDs: c.members.map(\.id))
            default: return TraceItem(id: c.id, entryID: first, glyph: c.kind == .voice ? .voice : .photo, text: .home("trace.kept.n", .int(n)), at: c.to, count: n, mergedIDs: c.members.map(\.id))
            }
        case .summary(let s):
            return TraceItem(id: s.id, entryID: s.memoryIDs.first, glyph: .screenshot, text: .home("trace.kept.shots", .int(s.count)), at: s.at, count: s.count, mergedIDs: s.memoryIDs)
        case .slip(let s):
            return slip(s, session: session)
        case .dayBreak, .undo, .hidden:
            return nil
        }
    }

    /// "Kept: <the note>" for a kept text note. A note the agent saved (a report) is Markdown: `TraceFormatter.sentence` names it
    /// through `MarkdownPlain.line`, so the Trace never shows "# Kangguan Technology ...".
    static func kept(_ l: NoteLineModel) -> TraceItem {
        TraceItem(id: l.id, entryID: l.id, glyph: .note, text: TraceFormatter.sentence("trace.kept.note", body: l.text, budget: .kept), at: l.at)
    }

    @MainActor private static func slip(_ s: SlipModel, session: NoteSession) -> TraceItem? {
        func make(_ g: TraceGlyph, _ t: V4Sentence) -> TraceItem { TraceItem(id: s.id, entryID: s.id, glyph: g, text: t, at: s.at) }
        let title = s.title ?? s.body ?? ""
        switch s.payload {
        case .voice(let p):
            switch p.state {
            case .live: return nil
            case .transcribing: return make(.voice, .home("transcribing"))
            case .failed: return make(.voice, .home("transcribe.fail"))
            case .ready:
                // Round 6: words on their way through the router are not "Kept" yet; once routed, the Trace says what was made.
                if session.model.listen.isFollowing(s.id) { return make(.voice, .home("trace.deciding")) }
                if let v = session.voiceTraces[s.id] { return make(v.glyph, v.text) }
                return make(.voice, .home("trace.kept.voice", .text(HomeFormat.clock(p.duration ?? 0))))
            }
        case .media(let p):
            _ = p
            return s.kind == .photo ? make(.photo, .home("trace.kept.photo")) : make(.screenshot, .home("trace.kept.screenshot"))
        case .link(let p):
            return make(.link, .home("trace.kept.link", .text(p.host)))
        case .showAndTell(let p):
            if p.state == .live { return nil }
            return make(.tell, .home("trace.kept.tell", .text(HomeFormat.clock(p.duration ?? 0))))
        case .file:
            return make(.paste, TraceFormatter.sentence("trace.kept.note", body: title, budget: .kept))
        case .ask(let p):
            switch p.state {
            case .local: return make(.offline, .home("trace.offline"))
            case .failed:
                return p.failure == AskFailure.offline.rawValue ? make(.offline, .home("trace.offline")) : make(.ask, .home("trace.saved"))
            default: return make(.ask, TraceFormatter.sentence("trace.asked", body: p.question, budget: .asked))
            }
        case .task(let p):
            let t = p.state
            switch t {
            case .queued: return make(.taskQueued, TraceFormatter.sentence("trace.queued", body: title, budget: .task))
            case .done:
                // A turn the computer started by itself (a background task's notice) is not something the owner sent: no trace.
                if isSystemTurn(p.taskID) { return nil }
                return make(.taskDone, TraceFormatter.sentence("trace.done", body: title, budget: .task))
            case .failed: return make(.taskFailed, TraceFormatter.sentence("trace.failed", body: title, budget: .failed))
            case .draft, .sent, .running, .cancelled: return nil
            }
        case .approve(let p):
            let state = session.stage.localDecisions[s.id].map { $0 ? ApprovalRecord.State.allowed : .denied } ?? p.state
            switch state {
            case .waiting: return nil
            case .allowed: return make(.approval, TraceFormatter.sentence("trace.approved", body: title, budget: .task))
            case .denied: return make(.approval, TraceFormatter.sentence("trace.denied", body: title, budget: .task))
            case .expired: return make(.approval, TraceFormatter.sentence("trace.expired", body: title, budget: .task))
            }
        case .result:
            return make(.taskDone, TraceFormatter.sentence("trace.done", body: title, budget: .task))
        case .mark(let m):
            if s.kind == .permission, m.key == "mic", m.state == "denied" { return make(.mic, .home("trace.mic")) }
            return nil
        case .setting, .dayNote:
            return nil
        }
    }
}

extension TraceMaker {
    /// A turn of an Inbox session that the computer started itself (`origin: system`, such as a background task's notification).
    @MainActor static func isSystemTurn(_ ref: String) -> Bool {
        guard InboxRefs.isInbox(task: ref), let c = InboxWiring.center, let s = c.session(forTask: ref) else { return false }
        return c.turns(s.id).first { $0.id == ref }?.isSystem ?? false
    }
}

enum HomeFormat {
    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
