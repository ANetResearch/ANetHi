import Foundation

// What a surface of this phone may decide for a request from an ANet Inbox (design: one approval policy across the card, the phone and
// the desktops; the Inbox is the only arbiter and every surface also enforces its own subset). The phone checks an answer with the same
// rules as the Inbox (`judge`, a port of the contract's `Judge`) before it sends anything, and hides what a surface may not do.

/// Where on the phone an answer is given (`answer.via`).
public enum InboxSurface: String, Sendable, Hashable, CaseIterable {
    case app
    case notification
    case widget
    case watch
    case liveActivity = "live-activity"

    /// Away from the application itself: a lock screen, a notification, a widget, a watch, a Live Activity. Such an answer may allow at
    /// most medium risk, for this once; declining is possible everywhere.
    public var isRemote: Bool { self != .app }
}

/// What one surface offers for one request.
public struct InboxActions: Sendable, Hashable {
    /// Allowing (or answering with anything but the option that declines) is offered.
    public var canAllow: Bool
    /// Allowing needs the in-app press and hold (high risk or raw private content).
    public var allowNeedsHold: Bool
    /// The scopes an allowing answer may take on this surface.
    public var scopes: [String]
    /// Declining is always possible.
    public var canDeny: Bool { true }
    /// The surface offers "Open" instead of allowing: the decision belongs in the app.
    public var opensApp: Bool
}

/// The outcome of `InboxPolicy.judge`: the verdict, or the reason of the refusal (the same codes the Inbox puts in its acknowledgement).
public struct InboxVerdict: Sendable, Hashable {
    public var state: String          // allowed, denied, chosen
    public var choice: Int?
    public var choices: [Int]?
    public var values: [[String]]?
    public var text: String?
    public var scope: String?
    public var until: Int64?
}

public enum InboxPolicy {
    public static let scopeOnce = "once", scopeTask = "task", scopeTimed = "timed"
    /// Contract 1.2: allow for the rest of the session (keyed by session and tool, or by session and the exact command for Bash). Only for
    /// risk at most 1 (medium), and only when the request offers it.
    public static let scopeSession = "session"

    /// Contract `RemoteSurface`: only the app, a card and a desktop panel are not remote; a surface the contract does not name counts as remote.
    public static func isRemote(via: String?) -> Bool {
        switch via ?? "" {
        case "", "app", "card", "panel": false
        default: true
        }
    }

    /// The scopes a request allows (contract `ScopesOf`): `once` for high risk or when none are named.
    public static func scopes(of a: InboxAsk) -> [String] {
        guard let s = a.scopes, !s.isEmpty, !a.isHighRisk else { return [scopeOnce] }
        return s
    }

    /// What `surface` may offer for `a`. A remote surface never allows high risk: it offers "Open" instead (the in-app hold decides),
    /// and only `once`. In the app, high risk is allowed once with the hold.
    public static func actions(_ a: InboxAsk, on surface: InboxSurface) -> InboxActions {
        if surface.isRemote {
            if a.isHighRisk { return InboxActions(canAllow: false, allowNeedsHold: true, scopes: [], opensApp: true) }
            return InboxActions(canAllow: true, allowNeedsHold: false, scopes: [scopeOnce], opensApp: false)
        }
        return InboxActions(canAllow: true, allowNeedsHold: a.isHighRisk, scopes: scopes(of: a), opensApp: false)
    }

    /// Port of the contract's `Judge`: checks `ans` against `a` from a device that may allow up to `maxRisk` and shows details (or not),
    /// at `now`. Returns the verdict or the refusal reason. Whether the request is still open is the caller's to check.
    public static func judge(_ a: InboxAsk, _ ans: InboxAnswer, maxRisk: Int = 2, details: Bool = true, now: Int64) -> Result<InboxVerdict, InboxRefusal> {
        var v = InboxVerdict(state: "")
        var choice = -1
        if let c = ans.choice {
            if c < 0 || c >= a.options.count { return .failure(.init(InboxReason.badChoice)) }
            choice = c
        }
        if choice == a.deny {
            v.state = a.type == InboxAsk.approval ? "denied" : "chosen"
            v.choice = choice
            return .success(v)
        }
        let given = ans.choices ?? [], values = ans.values ?? []
        switch a.form {
        case InboxAsk.formMulti:
            var chosen = given
            if choice >= 0 {
                if !given.isEmpty { return .failure(.init(InboxReason.badValues)) }
                chosen = [choice]
            }
            if chosen.isEmpty {
                if a.freeBytes == 0 { return .failure(.init(InboxReason.badValues)) }
                if (ans.text ?? "").isEmpty { return .failure(.init(InboxReason.textRequired)) }
            } else {
                if let r = judgeChoices(a, chosen) { return .failure(.init(r)) }
                if chosen.count == 1 && given.isEmpty { v.choice = chosen[0] }
                v.choices = chosen
            }
        case InboxAsk.formQuestions:
            if values.isEmpty || !given.isEmpty { return .failure(.init(InboxReason.badValues)) }
            if let r = judgeValues(a, values) { return .failure(.init(r)) }
            v.values = values
            if choice >= 0 { v.choice = choice }
        default:
            if !given.isEmpty || !values.isEmpty { return .failure(.init(InboxReason.badValues)) }
            if choice < 0 {
                if a.freeBytes == 0 { return .failure(.init(InboxReason.badChoice)) }
                if (ans.text ?? "").isEmpty { return .failure(.init(InboxReason.textRequired)) }
            } else {
                v.choice = choice
            }
        }
        if a.freeBytes > 0 {
            if (ans.text ?? "").utf8.count > a.freeBytes { return .failure(.init(InboxReason.textTooLong)) }
            v.text = ans.text
        } else if a.form == nil || a.form == "" {
            v.text = ans.text
        }
        // Allowing.
        let remote = isRemote(via: ans.via)
        var mr = maxRisk, det = details
        if remote { mr = min(mr, 1); det = false }
        let risk = a.isHighRisk ? 2 : a.risk
        if remote && risk >= 2 { return .failure(.init(InboxReason.remoteSurface)) }
        if risk > mr || (a.isHighRisk && ans.hold != true) { return .failure(.init(InboxReason.needsHold)) }
        let scope = (ans.scope ?? "").isEmpty ? scopeOnce : ans.scope!
        let allowed = det ? scopes(of: a) : [scopeOnce]
        if !allowed.contains(scope) { return .failure(.init(InboxReason.scopeNotAllowed)) }
        if scope == scopeSession && risk > 1 { return .failure(.init(InboxReason.scopeNotAllowed)) }
        if scope == scopeTimed {
            let until = ans.until ?? 0
            if ans.auth != "device" || until <= now || until > now + InboxWire.maxTTL { return .failure(.init(InboxReason.scopeNotAllowed)) }
            v.until = until
        }
        v.scope = scope
        v.state = a.type == InboxAsk.approval ? "allowed" : "chosen"
        return .success(v)
    }

    static func judgeChoices(_ a: InboxAsk, _ chosen: [Int]) -> String? {
        var seen = Set<Int>()
        for c in chosen {
            if c < 0 || c >= a.options.count || c == a.deny || seen.contains(c) { return InboxReason.badValues }
            seen.insert(c)
        }
        if let m = a.multi, chosen.count < m.min || chosen.count > m.max { return InboxReason.badValues }
        return nil
    }

    static func judgeValues(_ a: InboxAsk, _ values: [[String]]) -> String? {
        let qs = a.questions ?? []
        if values.count != qs.count { return InboxReason.badValues }
        for (i, q) in qs.enumerated() {
            let vs = values[i]
            let labels = (q.options ?? []).map(\.label)
            if vs.isEmpty { return labels.isEmpty ? InboxReason.textRequired : InboxReason.badValues }
            if q.multi != true && vs.count > 1 { return InboxReason.badValues }
            var seen = Set<String>()
            for s in vs {
                if seen.contains(s) { return InboxReason.badValues }
                seen.insert(s)
                if labels.contains(s) { continue }
                let free = q.free ?? 0
                if free == 0 { return InboxReason.badValues }
                if s.isEmpty { return InboxReason.textRequired }
                if s.utf8.count > free { return InboxReason.textTooLong }
            }
        }
        return nil
    }

    /// Clips free text to `limit` bytes at a character boundary (an answer never carries more than the request allows).
    public static func clip(_ s: String, bytes limit: Int) -> String {
        guard s.utf8.count > limit else { return s }
        var out = ""
        for ch in s {
            if out.utf8.count + String(ch).utf8.count > limit { break }
            out.append(ch)
        }
        return out
    }
}

/// A refusal reason (the Inbox's code).
public struct InboxRefusal: Error, Sendable, Hashable {
    public var reason: String
    public init(_ reason: String) { self.reason = reason }
}
