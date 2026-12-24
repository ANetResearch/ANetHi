import ANetWire
import Foundation

/// The extension's job for a ring push (design 4.3.5), without UserNotifications so it can be tested: open the sealed body with the keys
/// of the paired Inboxes, check its binding to the collapse value and its freshness, look it up in the ledger, and say what the
/// notification shows, how it sounds and what it carries. No network; it records the ring in the ledger before it returns.
///
/// A ring push carries `anet.s` (the sealed body, 2086 characters) and `anet.c` (its collapse value, 22 characters); everything else in it
/// is the same for every kind. Failures: `locked`, `no_keys`, `entitlement` and `keys` keep the sound with words that fit every ring (the
/// app reopens the banner after its next sync); `bad_size` and `bad_ring` are silent and counted.
public enum RingRun {
    public struct Output: Sendable, Equatable {
        public enum Level: String, Sendable { case passive, active, timeSensitive }
        public var title: String
        public var subtitle: String
        public var body: String
        public var sound: Bool
        public var level: Level
        public var category: String
        public var thread: String
        /// Replaces the notification's `userInfo` entirely.
        public var userInfo: [String: String]
        /// Identifiers of the app's own notices for the same item, removed before this one is delivered.
        public var removeLocal: [String]
        /// For the log: the kind, or why the words are generic. Never a key, a name or text.
        public var detail: String
    }

    /// Whether a notification's `userInfo` is a ring push.
    public static func isRing(_ userInfo: [AnyHashable: Any]) -> Bool { (userInfo["anet"] as? [String: Any])?["s"] != nil }

    /// What is in place while the extension works (and if the system's time runs out): the words that fit every ring, with sound.
    public static func placeholder(userInfo: [AnyHashable: Any], language: String?) -> Output {
        let anet = userInfo["anet"] as? [String: Any]
        return failed("timeout", sealed: anet?["s"] as? String, collapse: anet?["c"] as? String, language: language)
    }

    static func failed(_ why: String, sealed: String?, collapse: String?, language: String?) -> Output {
        let w = Words(language: language)
        var info: [String: String] = [RingInfo.failKey: why]
        if let sealed { info[RingInfo.sealedKey] = sealed }
        if let collapse { info[RingInfo.collapseKey] = collapse }
        return Output(title: w.s("notify.title"), subtitle: "", body: w.s("ring.fallback"), sound: true, level: .active, category: RingCategory.task,
                      thread: RingCategory.thread, userInfo: info, removeLocal: [], detail: why)
    }

    static func unreadable(_ why: String, ledger: RingLedger?, language: String?, now: Date) -> Output {
        ledger?.noteFailure(now: now)
        let w = Words(language: language)
        return Output(title: w.s("notify.title"), subtitle: "", body: w.s("ring.unreadable"), sound: false, level: .passive, category: RingCategory.task,
                      thread: RingCategory.thread, userInfo: [RingInfo.failKey: why], removeLocal: [], detail: why)
    }

    /// Opens a ring push. `keys` nil: the build has no keychain access group (`entitlement`). `inboxes`: the names of `ring-inboxes.json`.
    /// `identifier`: the delivered request's identifier, compared with the collapse value only when `checkIdentifier` (device check T-D22).
    public static func open(userInfo: [AnyHashable: Any], keys: RingKeyStore?, inboxes: [String: String], ledger: RingLedger?, previews: Bool,
                            language: String?, now: Date = Date(), identifier: String? = nil, checkIdentifier: Bool = false) -> Output {
        let anet = userInfo["anet"] as? [String: Any]
        let s = anet?["s"] as? String, c = anet?["c"] as? String
        // 1. Sizes.
        guard let s, let sealed = InboxRing.decodeSealed(s), let c, InboxRing.isB64(c, count: InboxRing.collapseLen) else {
            return unreadable("bad_size", ledger: ledger, language: language, now: now)
        }
        // 2. Keys.
        guard let keys else { return failed("entitlement", sealed: s, collapse: c, language: language) }
        let sets: [RingKeyStore.KeySet]
        do { sets = try keys.sets() } catch SharedKeyError.protectedDataUnavailable { return failed("locked", sealed: s, collapse: c, language: language) }
        catch SharedKeyError.missingEntitlement { return failed("entitlement", sealed: s, collapse: c, language: language) }
        catch { return failed("keys", sealed: s, collapse: c, language: language) }
        guard !sets.isEmpty else { return failed("no_keys", sealed: s, collapse: c, language: language) }
        // 3. Open, parse, binding to the collapse value.
        var opened: (RingKeyStore.KeySet, InboxRing.Body)?
        for k in sets {
            guard let plain = try? InboxRing.open(key: k.seal, collapse: c, sealed: sealed) else { continue }
            guard let b = try? InboxRing.Body.parse(plain), InboxRing.collapse(key: k.collapse, group: b.group) == c else { break }
            opened = (k, b)
            break
        }
        guard let o = opened else { return unreadable("bad_ring", ledger: ledger, language: language, now: now) }
        let (k, raw) = o
        if checkIdentifier, let identifier, identifier != c { return unreadable("bad_ring", ledger: ledger, language: language, now: now) }
        // 4. Characters a banner must not render.
        var b = raw
        var replaced = false
        for f in [\InboxRing.Body.title, \InboxRing.Body.body, \InboxRing.Body.agent] {
            let r = InboxRing.text(b[keyPath: f]); b[keyPath: f] = r.text; replaced = replaced || r.replaced
        }
        if let by = b.close?.by { b.close?.by = InboxRing.text(by).text }
        if replaced, b.ask != nil { b.ask?.clipped = true }
        return word(b, keys: k, inboxes: inboxes, ledger: ledger, previews: previews, language: language, now: now)
    }

    /// What a failure banner (`anet.fail` beside `anet.s` and `anet.c`) was about, once the keys are readable (design 4.3.6): the inbox
    /// key whose keys open it, the ring's kind, message id, the body's `ref` (the task or request id) and the local reference. Nothing is
    /// recorded; nil while it still cannot be opened.
    public struct Reopened: Sendable, Equatable {
        public var inbox: String
        public var kind: String
        public var id: String
        public var subject: String
        public var ref: String
    }

    public static func reopen(userInfo: [AnyHashable: Any], keys: RingKeyStore, ledger: RingLedger?) -> Reopened? {
        guard let s = userInfo[RingInfo.sealedKey] as? String, let c = userInfo[RingInfo.collapseKey] as? String,
              let sealed = InboxRing.decodeSealed(s), InboxRing.isB64(c, count: InboxRing.collapseLen), let sets = try? keys.sets() else { return nil }
        for k in sets {
            guard let plain = try? InboxRing.open(key: k.seal, collapse: c, sealed: sealed) else { continue }
            guard let b = try? InboxRing.Body.parse(plain), InboxRing.collapse(key: k.collapse, group: b.group) == c else { return nil }
            return Reopened(inbox: k.inbox, kind: b.kind, id: b.id, subject: b.ref, ref: ref(b, inbox: k.inbox, ledger: ledger))
        }
        return nil
    }

    /// The local reference of what a ring is about.
    static func ref(_ b: InboxRing.Body, inbox key: String, ledger: RingLedger?) -> String {
        switch b.kind {
        case InboxRing.kindDone, InboxRing.kindFailed: return RingRefs.task(key, b.ref)
        case InboxRing.kindAsk: return RingRefs.request(key, b.ref, approval: b.ask?.type == "approval")
        case InboxRing.kindAttention: return b.task.isEmpty ? (b.ref.isEmpty ? "" : RingRefs.task(key, b.ref)) : RingRefs.task(key, b.task)
        case InboxRing.kindClose:
            // The request's own ring says whether it was an approval or a question. Without it (an offline phone receives only the
            // close) the approval form stands for both: `RingInfo.refs` names the question too, and the app resolves it.
            return ledger?.entry(inbox: key, id: b.ref)?.ref ?? RingRefs.request(key, b.ref, approval: true)
        default: return ""
        }
    }

    static func word(_ b: InboxRing.Body, keys k: RingKeyStore.KeySet, inboxes: [String: String], ledger: RingLedger?, previews: Bool, language: String?,
                     now: Date) -> Output {
        let w = Words(language: language)
        let key = k.inbox
        let ref = Self.ref(b, inbox: key, ledger: ledger)
        let computer = inboxes[key].map { InboxRing.text($0).text } ?? ""
        let place = w.place(agent: b.agent, computer: computer)
        let nowS = Int64(now.timeIntervalSince1970)
        let stale = nowS - b.sent > InboxRing.ttlS + InboxRing.skewS
        let duplicate = ledger?.entry(inbox: key, id: b.id) != nil
        let closedBefore = b.kind == InboxRing.kindAsk ? ledger?.closed(inbox: key, ref: b.ref) : nil
        let expired = b.kind == InboxRing.kindAsk && (b.ask?.expires ?? 0) <= nowS

        // The words of the kind.
        var title = w.s("notify.title"), subtitle = "", body = ""
        var level: Output.Level = .active
        var category = RingCategory.task
        switch b.kind {
        case InboxRing.kindDone, InboxRing.kindFailed:
            let failed = b.kind == InboxRing.kindFailed
            level = failed ? .timeSensitive : .active
            if previews {
                title = b.title.isEmpty ? w.s("notify.title") : b.title
                subtitle = w.f(failed ? "ring.failed" : "ring.finished", place)
                body = b.body
            } else {
                body = w.s(failed ? "ring.off.failed" : "ring.off.done")
            }
        case InboxRing.kindAsk:
            let a = b.ask ?? InboxRing.Ask(type: "approval", risk: 2, deny: 0, expires: 0, clipped: true)
            let approval = a.type == "approval"
            level = .timeSensitive
            category = RingCategory.forRequest(type: a.type, form: a.form, risk: a.risk, free: a.free, clipped: a.clipped, previews: previews)
            if previews {
                title = approval ? w.s(a.form == "plan" ? "ring.plan" : "ring.approval") : w.s("ring.question")
                subtitle = b.title.isEmpty ? place : (place.isEmpty ? b.title : place + " · " + b.title)
                body = b.body
            } else {
                body = w.s(approval ? "ring.off.approval" : "ring.off.question")
            }
        case InboxRing.kindAttention:
            level = .timeSensitive
            if previews {
                title = w.s("ring.attention"); subtitle = place; body = b.body
            } else {
                body = w.s("ring.off.attention")
            }
        case InboxRing.kindClose:
            level = .passive
            title = w.closeWords(b.close ?? InboxRing.Close(reason: "cancelled"))
            subtitle = place
        default:
            body = w.s("notify.generic")
        }

        // Stale, duplicate, closed or expired: shown without sound or actions.
        var sound = b.kind != InboxRing.kindClose
        var detail = b.isKnown ? b.kind : "later"
        if stale || duplicate {
            sound = false; level = .passive; category = RingCategory.task
            subtitle = subtitle.isEmpty ? w.s("ring.earlier") : w.s("ring.earlier") + " · " + subtitle
            detail = stale ? "stale" : "duplicate"
        } else if let cl = closedBefore {
            sound = false; level = .passive; category = RingCategory.task
            title = w.closeWords(InboxRing.Close(reason: cl.reason, by: cl.by)); subtitle = place; body = ""
            detail = "closed"
        } else if expired {
            sound = false; level = .passive; category = RingCategory.task
            body = w.s("ring.requestExpired")
            detail = "expired"
        }
        // The burst rule: a ring of the same or lower urgency than one that sounded less than 15 s ago is silent.
        if sound, let ledger, !ledger.sounds(urgency: b.urgency, now: now) { sound = false }

        let info = RingInfo(ref: ref, msg: b.id, inbox: key, kind: b.kind,
                            ask: b.ask.map { RingInfo.Ask(id: b.ref, type: $0.type, form: $0.form, risk: $0.risk, deny: $0.deny, free: $0.free, expires: $0.expires) })
        var remove: [String] = []
        if b.kind == InboxRing.kindClose {
            remove = [RingRefs.notice(RingRefs.request(key, b.ref, approval: true)), RingRefs.notice(RingRefs.request(key, b.ref, approval: false))]
        } else if !ref.isEmpty, !duplicate, !stale {
            remove = [RingRefs.notice(ref)]
        }
        // The ledger, before the content is handed over.
        if let ledger {
            if !duplicate { try? ledger.record(RingLedger.Entry(ref: ref, kind: b.kind, at: b.at, sent: b.sent, sound: sound), inbox: key, id: b.id) }
            if b.kind == InboxRing.kindClose, let cl = b.close {
                try? ledger.recordClosed(RingLedger.Closed(reason: cl.reason, by: cl.by, at: b.at), inbox: key, ref: b.ref)
            }
            if sound { try? ledger.noteSound(urgency: b.urgency, inbox: key, id: b.id, now: now) }
        }
        return Output(title: String(title.prefix(120)), subtitle: String(subtitle.prefix(160)), body: body, sound: sound, level: level, category: category,
                      thread: RingCategory.thread, userInfo: info.userInfo(collapseKey: k.collapse), removeLocal: remove, detail: detail)
    }

    /// The words of the extension (`Notify.xcstrings`), in the app's language.
    struct Words {
        let b: Bundle
        init(language: String?) { b = NotifyStrings.bundle(language: language) }
        func s(_ key: String) -> String { NotifyStrings.string(key, b) }
        func f(_ key: String, _ args: CVarArg...) -> String { String(format: s(key), arguments: args) }
        /// "{agent} on {computer}", or whichever of the two is known.
        func place(agent: String, computer: String) -> String {
            switch (agent.isEmpty, computer.isEmpty) {
            case (false, false): f("ring.place", agent, computer)
            case (false, true): agent
            case (true, false): computer
            case (true, true): ""
            }
        }
        func closeWords(_ c: InboxRing.Close) -> String {
            switch c.reason {
            case "answered": c.by.isEmpty ? s("ring.answered") : f("ring.answeredAt", c.by)
            case "expired": s("ring.expired")
            default: s("ring.withdrawn")
            }
        }
    }
}
