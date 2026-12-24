import CryptoKit
import Foundation

// ANet Inbox 0.4.1 on the phone (feature `ring`, design "Audible push", 4.3.4 to 4.3.8). The phone declares a ring secret to each Inbox
// it wants audible notifications from; the Inbox seals each result, failure and request for it and hands it to the relay, which pushes
// it to the phone through APNs; the Notification Service Extension opens it without the network. This file holds what HiCore does:
// - the declaration travels with `hello` (`InboxQuery.hello(name:ring:)`), and the declaration line recorded per Inbox names the ring
//   tag, so a new secret or URL is declared at the next sync;
// - the Inbox reports the ring state in its `hello` and `sync` answers; after each report the rules of 4.3.4 decide whether this sync
//   sends `hello` again (at most once per sync), registers with the relay again, or does nothing;
// - before the app posts a notice of its own it asks whether the extension already delivered that ring (`InboxRingSource.rang`);
// - an answer from a ring's banner works without the request in the Vault (`answer(ring:)`);
// - failure banners are reposted as the app's own notices once the keys are readable (`repost`).
// The keys, the relay registration and the ledger belong to the app (`InboxRingSource`); HiCore never sees a seal or collapse key.

/// A ring declaration (`hello`'s `ring`): the ring secret (32 bytes, base64url without padding), the relay's ring URL and a sequence
/// number strictly greater than the last one declared to that Inbox (milliseconds of the declaration).
public struct InboxRingDecl: Codable, Sendable, Hashable {
    public var key: String
    public var url: String
    public var seq: Int64
    public init(key: String, url: String, seq: Int64) { self.key = key; self.url = url; self.seq = seq }

    /// The ring tag: the first 4 bytes of SHA-256(secret || url), hex. The Inbox reports it with the state; "" when the key does not
    /// decode.
    public var tag: String { Self.tag(key: key, url: url) }

    public static func tag(key: String, url: String) -> String {
        guard let s = secret(key) else { return "" }
        let h = SHA256.hash(data: Data(s + Array(url.utf8)))
        return h.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// The 32 bytes of a key in base64url without padding (43 characters); nil otherwise.
    public static func secret(_ key: String) -> [UInt8]? {
        guard key.utf8.count == 43, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var b64 = key.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += "="
        guard let d = Data(base64Encoded: b64), d.count == 32 else { return nil }
        // Canonical: the unused low bits of the last character are zero.
        guard d.base64EncodedString().dropLast() == b64.dropLast() else { return nil }
        return Array(d)
    }
}

/// What an Inbox says about this phone's rings (`ring` in the `hello` and `sync` answers). Read leniently: a missing member is "".
public struct InboxRingReport: Codable, Sendable, Hashable {
    public var state: String
    public var tag: String
    public init(state: String, tag: String = "") { self.state = state; self.tag = tag }
    enum CodingKeys: String, CodingKey { case state, tag }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        state = (try? c.decodeIfPresent(String.self, forKey: .state)) ?? ""
        tag = (try? c.decodeIfPresent(String.self, forKey: .tag)) ?? ""
    }

    /// `hello`: stored and armed; the key, the URL or the sequence number refused; the device is not a pull device; rings are off.
    public static let armed = "armed", badKey = "bad_key", badURL = "bad_url", notPull = "not_pull", stale = "stale", off = "off"
    /// `sync`: no valid declaration stored; the relay does not know the ring token; the relay does not take rings; another failure.
    public static let none = "none", unknownRing = "unknown_ring", unsupported = "unsupported", error = "error"

    public var isArmed: Bool { state == Self.armed }
}

/// The ring state of one paired Inbox on the phone.
public struct InboxRingState: Codable, Sendable, Hashable {
    /// The latest report and when it came.
    public var report: InboxRingReport?
    public var reportAt: Date?
    /// A tag the Inbox refused (`stale`, `bad_*`): not declared again before `heldAt` + 24 h or `InboxANetClient.ringRefresh`.
    public var heldTag: String?
    public var heldAt: Date?
    /// The last `hello` the Inbox answered or itself refused (the 24 h backstop).
    public var helloAt: Date?
    /// Since when rings are wanted from this Inbox and it does not report them armed with the phone's tag (the drawer warns after
    /// 10 min). Nil while armed or not wanted.
    public var notArmedSince: Date?
    public init() {}
}

/// The app's side of rings (RingCenter): the secret and its declaration, the relay registration, and the extension's ledger. Every
/// `inbox` is the Inbox's AID (`InboxIDs.key` gives the key the ledger and the keychain use).
public protocol InboxRingSource: Sendable {
    /// The tag of the declaration the phone wants this Inbox to hold now; nil while rings are not wanted from it (notifications off,
    /// no APNs token, the relay does not take rings).
    func wantedTag(inbox: String) async -> String?
    /// The declaration to send now, with a new sequence number; nil while not wanted.
    func declare(inbox: String) async -> InboxRingDecl?
    /// The relay did not know the ring token (`unknown_ring`): register with it again before the next declaration.
    func reregister(inbox: String) async
    /// A report arrived (`armed`: armed with the phone's current tag).
    func reported(inbox: String, report: InboxRingReport?, armed: Bool) async
    /// Whether the extension delivered the ring of message `message` (its ledger entry): the app then posts no notice of its own.
    func rang(inbox: String, message: String) async -> Bool
}

/// What the Vault knows of the item of a ring (`InboxANetClient.ringItem`).
public enum InboxRingItem: Sendable, Equatable {
    /// A request still open.
    case open
    /// A request answered, closed, cancelled or expired, or a task the Vault holds.
    case settled
    /// Not in the Vault (yet).
    case unknown
}

/// The request a ring's banner answers when the Vault does not hold it yet: its fields from the ring's verified `userInfo`.
public struct InboxRingAsk: Sendable, Hashable {
    /// The Inbox's key (`InboxIDs.key`), as the ring carries it.
    public var inboxKey: String
    public var id: String
    public var type: String
    public var form: String
    public var risk: Int
    public var deny: Int
    public var free: Int
    public var expires: Int64
    public init(inboxKey: String, id: String, type: String, form: String, risk: Int, deny: Int, free: Int, expires: Int64) {
        self.inboxKey = inboxKey; self.id = id; self.type = type; self.form = form; self.risk = risk; self.deny = deny; self.free = free; self.expires = expires
    }

    /// The request as far as the ring tells it: the options are unnamed, enough for the banner's actions (Allow once, Deny, Skip, Reply).
    func stub(at: Int64) -> InboxMessage {
        let allow = deny == 0 ? 1 : 0
        let count = type == InboxAsk.approval ? max(deny, allow) + 1 : deny + 1
        let a = InboxAsk(type: type, risk: risk, expires: expires, options: Array(repeating: "", count: max(1, count)), deny: deny,
                         form: form.isEmpty ? nil : form, free: free > 0 ? free : nil)
        return InboxMessage(id: id, kind: InboxKind.ask, at: at, ask: a)
    }
}

extension InboxANetClient {
    /// How long a refused tag is held, and how often `hello` is sent again at the latest.
    static let ringBackstop: TimeInterval = 24 * 3600

    /// Whether the Inbox offers rings (it lists `ring` in its features).
    nonisolated static func offersRing(_ p: InboxPeer) -> Bool { p.info?.features?.contains(InboxWire.featRing) == true }

    /// The declaration line this phone wants an Inbox to have taken.
    func wantedDeclaration(_ p: InboxPeer) async -> String {
        guard let src = ringSource, Self.offersRing(p) else { return InboxWire.declaration }
        return InboxWire.declaration(ringTag: await src.wantedTag(inbox: p.aid))
    }

    /// The ring declaration for the next `hello` to `aid`, and its line.
    func helloRing(_ aid: String) async -> (InboxRingDecl?, String) {
        guard let src = ringSource, let p = store.peer(aid), Self.offersRing(p), let d = await src.declare(inbox: aid) else { return (nil, InboxWire.declaration) }
        return (d, InboxWire.declaration(ringTag: d.tag))
    }

    /// Records a ring report of `aid` (`declaredTag`: the tag this phone has declared and still wants, nil when not wanted).
    func noteRing(_ aid: String, _ rep: InboxRingReport?, wanted: String?) async {
        guard var p = store.peer(aid) else { return }
        var st = p.ring ?? InboxRingState()
        st.report = rep
        st.reportAt = now()
        let armed = rep?.isArmed == true && wanted != nil && rep?.tag == wanted
        if wanted == nil || armed { st.notArmedSince = nil } else if st.notArmedSince == nil { st.notArmedSince = now() }
        if let rep, let wanted, rep.state == InboxRingReport.stale || rep.state.hasPrefix("bad_") { st.heldTag = wanted; st.heldAt = now() }
        p.ring = st
        try? store.put(p)
        await ringSource?.reported(inbox: aid, report: rep, armed: armed)
    }

    /// Whether `tag` was refused by the Inbox less than 24 h ago.
    func ringHeld(_ p: InboxPeer, tag: String) -> Bool {
        guard let st = p.ring, st.heldTag == tag, let at = st.heldAt else { return false }
        return now().timeIntervalSince(at) < Self.ringBackstop
    }

    /// The rules of 4.3.4 after a `sync` report of `aid`. Returns whether a `hello` was sent. `mayHello`: no `hello` was sent to it in
    /// this sync yet.
    func applyRingReport(_ aid: String, _ rep: InboxRingReport?, mayHello: Bool, background: Bool, deadline: Date) async -> Bool {
        guard let src = ringSource, let p = store.peer(aid) else { return false }
        let wanted = Self.offersRing(p) ? await src.wantedTag(inbox: aid) : nil
        await noteRing(aid, rep, wanted: wanted)
        guard mayHello, let rep, deadline.timeIntervalSince(now()) >= 8, let q = store.peer(aid) else { return false }
        if let wanted {
            switch rep.state {
            case InboxRingReport.armed where rep.tag == wanted:
                return false
            case InboxRingReport.unknownRing:
                await src.reregister(inbox: aid)
            case InboxRingReport.none, InboxRingReport.armed:
                if ringHeld(q, tag: wanted) { return false }
            default:
                // `unsupported`, `error`: the Inbox tests again by itself. `off`: rings are off there. A `hello` state here says nothing new.
                return false
            }
        }
        // Wanted and not armed with the phone's tag: declare again with a new sequence number. Not wanted, yet the Inbox reports: `hello`
        // without `ring` deletes its declaration.
        _ = try? await hello(aid, background: background, deadline: deadline.addingTimeInterval(-1))
        return true
    }

    /// The 24 h backstop: `hello` again to an Inbox that has not had one for 24 h (it may have gained `ring`, or lost the declaration).
    func ringBackstopDue(_ p: InboxPeer) -> Bool {
        guard ringSource != nil else { return false }
        guard let at = p.ring?.helloAt else { return true }
        return now().timeIntervalSince(at) >= Self.ringBackstop
    }

    /// The 24 h registration refresh of the app: refused tags may be declared again, and every Inbox gets `hello` at its next sync.
    public func ringRefresh() {
        for var p in store.peers() {
            var st = p.ring ?? InboxRingState()
            st.heldTag = nil; st.heldAt = nil; st.helloAt = nil
            p.ring = st
            try? store.put(p)
        }
    }

    /// Whether the extension already delivered the ring of `m` (then the app posts no notice of its own).
    func ringDelivered(_ m: InboxMessage, inbox: String) async -> Bool {
        guard let src = ringSource else { return false }
        return await src.rang(inbox: inbox, message: m.id)
    }

    // MARK: Failure banners and opened tasks

    /// A ring could not be opened when it arrived (keychain locked, no keys yet); the app has since opened its sealed text with the keys
    /// now readable. Reposts the item as the app's own notice when the Vault holds it as open (a request still open, a task it holds),
    /// by the rules of the app's notices. Returns whether a notice was posted; the app removes the generic banner only then, or when
    /// `ringItem` says the item is settled (design 4.3.6, 4.3.8).
    /// `kind`: the ring's kind; `ref`: its local reference (`inba_…`, `inbq_…` or `inbt_…`). `policy` false: the caller has decided that
    /// a notice may be posted now (a failure banner of a ring stands for an audible notice, which `bg.remind` does not govern).
    @discardableResult
    public func repost(kind: String, ref: String, policy: Bool = true) async -> Bool {
        if policy { guard await shouldNotifyNow() else { return false } }
        if InboxRefs.isInbox(request: ref) {
            guard let r = store.request(ref), r.state == .open, r.expiresAt > now() else { return false }
            guard let n = await requestNotice(r.message, ref: r.id, inbox: r.inbox, taskRef: r.taskRef) else { return false }
            await post(n)
            return true
        }
        guard InboxRefs.isInbox(task: ref), ((try? vault.task(id: ref)) ?? nil) != nil, let (inbox, _) = locate(ref) else { return false }
        let k: InboxNotice.Kind = kind == "attention" ? .message : .result
        await post(InboxNotice(ref: ref, kind: k, agent: ((try? vault.task(id: ref)) ?? nil)?.agent, risk: 0, urgent: kind != "done", summary: nil,
                               inbox: inbox))
        return true
    }

    /// What the Vault knows of the item a ring was about (`ref`: its local reference), for a failure banner opened later: a request still
    /// open (and not past its expiry), an item the phone has positively seen (a request answered, closed, cancelled or expired; a task it
    /// holds), or nothing yet. A request the Vault does not hold is never settled: a sync that started before the request was queued may
    /// finish after its ring was delivered (4.3.8).
    public func ringItem(ref: String) -> InboxRingItem {
        if InboxRefs.isInbox(request: ref) {
            guard let r = store.request(ref) else { return .unknown }
            return r.state == .open && r.expiresAt > now() ? .open : .settled
        }
        if InboxRefs.isInbox(task: ref) { return ((try? vault.task(id: ref)) ?? nil) != nil ? .settled : .unknown }
        return .unknown
    }

    /// A task was opened: its result notices and banners go.
    public func opened(taskRef: String) async {
        await withdraw([taskRef])
    }

    // MARK: Answering from a ring's banner

    /// Answers a request from a ring's banner. When the Vault holds the request, as `answer(_:_:surface:)`; otherwise from the ring's
    /// fields, with the same checks, at once and without a sync. An accepted answer records the request as answered, so that its copy
    /// fetched later is not shown as open.
    public func answer(ring: InboxRingAsk, _ response: InboxResponse, surface: InboxSurface, hold: Bool = false, deviceAuth: Bool = false,
                       background: Bool = false) async -> InboxAnswerOutcome {
        guard let p = store.peers().first(where: { $0.key == ring.inboxKey }) else { return .refused(InboxReason.unknown) }
        let ref = InboxRefs.request(ring.inboxKey, ring.id, approval: ring.type == InboxAsk.approval)
        if store.request(ref) != nil {
            return await answer(ref, response, surface: surface, hold: hold, deviceAuth: deviceAuth, background: background)
        }
        var r = InboxRequest(id: ref, inbox: p.aid, message: ring.stub(at: nowS), taskRef: nil)
        r.fromRing = true
        return await answer(request: r, response, surface: surface, hold: hold, deviceAuth: deviceAuth, background: background)
    }
}
