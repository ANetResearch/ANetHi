import ANetWire
import Foundation

// What the app and its Notification Service Extension share for the feature `ring` (ANet Inbox 0.4.1): local references, notification
// categories, the previews switch, the names of the paired Inboxes, and the references a delivered ring carries with their MAC.

/// The local identifiers of what comes from an Inbox. A copy of HiCore's `InboxRefs.task` and `InboxRefs.request` (the extension cannot
/// link HiCore, `scripts/check-deps.sh` rule 6); tests on both sides assert the same strings.
public enum RingRefs {
    public static func task(_ key: String, _ id: String) -> String { "inbt_\(key)_\(id)" }
    public static func request(_ key: String, _ askID: String, approval: Bool) -> String { (approval ? "inba_" : "inbq_") + key + "_" + askID }
    /// The identifier of the app's own notice for an item (`InboxNotifier.prefix`).
    public static let noticePrefix = "chat.anet.hi.inbox."
    public static func notice(_ ref: String) -> String { noticePrefix + ref }
    /// The other reference of the same request id: the question for an approval, the approval for a question; nil for anything else.
    public static func counterpart(_ ref: String) -> String? {
        if ref.hasPrefix("inba_") { return "inbq_" + ref.dropFirst(5) }
        if ref.hasPrefix("inbq_") { return "inba_" + ref.dropFirst(5) }
        return nil
    }
}

/// The notification categories the app registers (`InboxNotifier.Category`) and the thread of every Inbox notification.
public enum RingCategory {
    /// Low or medium risk, the whole request shown: Allow once and Deny.
    public static let approval = "chat.anet.hi.inbox.cat.approval"
    /// Deny only.
    public static let approvalHigh = "chat.anet.hi.inbox.cat.approval.high"
    /// A question that takes free text: Reply and Skip.
    public static let questionText = "chat.anet.hi.inbox.cat.question.text"
    /// Any other question: Skip.
    public static let question = "chat.anet.hi.inbox.cat.question"
    /// No actions.
    public static let task = "chat.anet.hi.inbox.cat.task"
    public static let thread = "chat.anet.hi.inbox"

    /// The category of a request (design 4.3.5, also for the app's own notices, 4.3.6). An approval offers Allow only when previews are
    /// on, the banner shows the whole request (`clipped` false), the risk is below 2 and it is not a plan; a question offers Reply when it
    /// takes free text in the form `""` or `question`.
    public static func forRequest(type: String, form: String, risk: Int, free: Int, clipped: Bool, previews: Bool) -> String {
        if type == "approval" {
            return previews && !clipped && risk < 2 && form != "plan" ? approval : approvalHigh
        }
        return free > 0 && (form.isEmpty || form == "question") ? questionText : question
    }
}

/// The switch "notification previews", in the App Group defaults so that the extension reads it. On unless the owner turned it off
/// (iOS's own Show Previews, When Unlocked by default, still guards the lock screen).
public enum RingPrefs {
    public static let previewsKey = "notify.previews"
    public static func previews(defaults: UserDefaults? = UserDefaults(suiteName: NotifyShared.appGroup)) -> Bool {
        (defaults?.object(forKey: previewsKey) as? Bool) ?? true
    }
    public static func setPreviews(_ on: Bool, defaults: UserDefaults? = UserDefaults(suiteName: NotifyShared.appGroup)) {
        defaults?.set(on, forKey: previewsKey)
    }
}

/// `ring-inboxes.json` in the App Group container: the name the phone records for each paired Inbox, by inbox key. The extension names
/// the computer from it for the key that opened a ring, never from the ring itself.
public enum RingInboxes {
    public static let file = "ring-inboxes.json"
    public static func url(container: URL? = NotifyShared.container()) -> URL? { container?.appendingPathComponent(file) }

    public static func read(from url: URL?) -> [String: String] {
        guard let url, let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        return m
    }

    public static func write(_ names: [String: String], to url: URL) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        try enc.encode(names).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// The references a delivered ring carries in `userInfo`, all strings, with `anet.mac` over them (`InboxRing.mac` with the collapse key
/// of the Inbox whose key opened the ring). The app acts on them only when the MAC verifies; otherwise a tap only opens the app.
public struct RingInfo: Sendable, Equatable {
    /// The request of an `ask` ring, enough to answer from the banner without the request in the Vault.
    public struct Ask: Sendable, Equatable {
        public var id: String
        public var type: String
        public var form: String
        public var risk: Int
        public var deny: Int
        public var free: Int
        public var expires: Int64
        public init(id: String, type: String, form: String, risk: Int, deny: Int, free: Int, expires: Int64) {
            self.id = id; self.type = type; self.form = form; self.risk = risk; self.deny = deny; self.free = free; self.expires = expires
        }
    }
    /// The local reference: `inbt_…` (a task), `inba_…` or `inbq_…` (a request), or "" (an attention notice without a task).
    public var ref: String
    /// The Inbox message id of the ring.
    public var msg: String
    /// The inbox key (`InboxIDs.key` of its AID).
    public var inbox: String
    public var kind: String
    public var ask: Ask?
    public init(ref: String, msg: String, inbox: String, kind: String, ask: Ask? = nil) {
        self.ref = ref; self.msg = msg; self.inbox = inbox; self.kind = kind; self.ask = ask
    }

    public static let macKey = "anet.mac"
    /// The members of a ring that could not be opened: the sealed text and collapse value (the app opens them again later) and why.
    public static let sealedKey = "anet.s", collapseKey = "anet.c", failKey = "anet.fail"

    /// The references this ring may stand for. A close ring names its request in the approval form when the request's own ring was
    /// never recorded on this phone (an offline phone receives only the close, since both share one collapse value): the request may as
    /// well be the question of that id, so a close ring stands for both and the app resolves it against the Vault.
    public var refs: [String] {
        guard kind == InboxRing.kindClose, let other = RingRefs.counterpart(ref) else { return [ref] }
        return [ref, other]
    }

    /// Every member but the MAC.
    public var fields: [String: String] {
        var f = ["anet.ref": ref, "anet.msg": msg, "anet.inbox": inbox, "anet.kind": kind]
        if let a = ask {
            f["anet.ask.id"] = a.id; f["anet.ask.type"] = a.type; f["anet.ask.form"] = a.form; f["anet.ask.risk"] = String(a.risk)
            f["anet.ask.deny"] = String(a.deny); f["anet.ask.free"] = String(a.free); f["anet.ask.expires"] = String(a.expires)
        }
        return f
    }

    /// The `userInfo` of the delivered notification: the members and their MAC.
    public func userInfo(collapseKey: [UInt8]) -> [String: String] {
        var f = fields
        f[Self.macKey] = InboxRing.mac(key: collapseKey, fields: fields)
        return f
    }

    /// Reads the members of `userInfo` (no check of the MAC).
    public static func read(_ userInfo: [AnyHashable: Any]) -> RingInfo? {
        func s(_ k: String) -> String? { userInfo[k] as? String }
        guard let ref = s("anet.ref"), let msg = s("anet.msg"), let inbox = s("anet.inbox"), let kind = s("anet.kind") else { return nil }
        var info = RingInfo(ref: ref, msg: msg, inbox: inbox, kind: kind)
        if let id = s("anet.ask.id") {
            guard let type = s("anet.ask.type"), let form = s("anet.ask.form"), let risk = s("anet.ask.risk").flatMap({ Int($0) }),
                  let deny = s("anet.ask.deny").flatMap({ Int($0) }), let free = s("anet.ask.free").flatMap({ Int($0) }),
                  let exp = s("anet.ask.expires").flatMap({ Int64($0) }) else { return nil }
            info.ask = Ask(id: id, type: type, form: form, risk: risk, deny: deny, free: free, expires: exp)
        }
        return info
    }

    /// The members of `userInfo` when their MAC verifies with a collapse key of their Inbox (current or previous); nil otherwise, or when
    /// `userInfo` carries members the MAC does not cover.
    public static func verified(_ userInfo: [AnyHashable: Any], keys: RingKeyStore) -> RingInfo? {
        guard let info = read(userInfo), let mac = userInfo[macKey] as? String else { return nil }
        let anet = userInfo.keys.compactMap { $0 as? String }.filter { $0.hasPrefix("anet.") && $0 != macKey }
        guard Set(anet) == Set(info.fields.keys) else { return nil }
        guard let sets = try? keys.sets(inbox: info.inbox) else { return nil }
        for k in sets where InboxRing.sameMAC(mac, InboxRing.mac(key: k.collapse, fields: info.fields)) { return info }
        return nil
    }
}
