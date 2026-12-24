import ANetNotify
import ANetWire
import Foundation
import HiCore
import OSLog
import UIKit
import UserNotifications

private nonisolated let inboxLog = Logger(subsystem: "chat.anet.hi", category: "inbox")

/// The ANet Inbox side of the app (phase 4 items 4.1 and 4.2, design 6.2). The client (`InboxANetClient`) is built with the runtime
/// (`HarnessHost.inboxClient`, over the node); here it meets the hub and the UI (`InboxCenter`), and the notifications it asks for.
@MainActor
enum InboxWiring {
    /// The center of the UI, once a hub exists and the client does.
    private(set) static var center: InboxCenter?
    /// Opens a page of the app for a tapped notification (`CommandBootstrap` sets it to the app model's shell route).
    static var open: ((ShellRoute) -> Void)?

    /// Words the client writes into the Vault (task steps, conversation lines), in the language of the moment.
    nonisolated static var texts: InboxTexts {
        var t = InboxTexts()
        t.waiting = V4.node("inbox.waiting")
        t.untitled = V4.node("inbox.untitled")
        t.started = V4.node("inbox.started")
        t.allowed = V4.node("inbox.allowed")
        t.denied = V4.node("inbox.denied")
        t.answered = V4.node("inbox.answered")
        t.expired = V4.node("inbox.expired")
        t.withdrawn = V4.node("inbox.withdrawn")
        t.skipped = V4.node("inbox.skipped")
        t.onDevice = { V4.node("inbox.on", $0) }
        t.thisPhone = V4.node("inbox.thisPhone")
        return t
    }

    /// Attaches the client to the hub: approvals from an Inbox are decided there, its questions join the pending tray, its changes reach
    /// the stream. Idempotent for the same client.
    static func attach(client: InboxANetClient, hub: CommandHub) {
        if let c = center, c.client === client {
            if hub.inbox !== c { hub.inbox = c; hub.reload() }
            return
        }
        let c = InboxCenter(client: client)
        center = c
        hub.inbox = c
        c.onChange = { [weak hub] days in
            guard let hub else { return }
            hub.reload()
            hub.onChange?(days)
        }
        Task { await client.configure(texts: texts, onChange: { days in c.clientChanged(days) }) }
        InboxNotifier.registerCategories()
        hub.reload()
        pushFollows(c, push: PushCenter.shared)
    }

    /// Contract 1.3: the center starts from the app's state, since the scene phase reaches it only on changes (`onChange` does not
    /// fire for the first phase). A cold launch that is about to come on screen still reports `.background` for a moment, so a
    /// background state is looked at again after a beat; a launch into the background stays not visible.
    static func followAppState() {
        guard let c = center else { return }
        let inFront = UIApplication.shared.applicationState != .background
        c.setForeground(inFront)
        guard !inFront else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            if UIApplication.shared.applicationState != .background { InboxWiring.center?.setForeground(true) }
        }
    }

    /// The push registration follows the Inboxes (4.4, owner decision 2026-12-12): silent wakes only while one is paired. Checked once
    /// now (a registration made before the client was attached), then at the first pairing and the last removal.
    static func pushFollows(_ c: InboxCenter, push: PushCenter) {
        c.onPairedChange = { [weak push] paired in
            push?.inboxPairingChanged()
            if paired { push?.firstInboxPaired() }           // notifications are asked for when the first Inbox is paired (rings, 4.3.1)
        }
        push.inboxPairingChanged()
    }

    #if DEBUG
    /// The scenes attach a client over a fake Inbox (`-HiInboxFake`).
    static func attachForScenes(client: InboxANetClient, hub: CommandHub) {
        center = nil
        attach(client: client, hub: hub)
    }
    #endif

    // MARK: Notification responses (4.2)

    /// What a notification is about: the app's own Inbox notice (its identifier names the item), or a ring the extension delivered,
    /// whose references come from its `userInfo` only when their MAC verifies with the collapse key of their Inbox (design "Audible
    /// push" 4.3.7). Anything else, a forged reference included, is nil: tapping it only opens the app.
    nonisolated struct Target: Equatable, Sendable {
        var ref: String
        var ring: RingInfo?
    }

    nonisolated static func target(identifier: String, userInfo: [AnyHashable: Any], keys: RingKeyStore?) -> Target? {
        if let ref = InboxNotifier.ref(identifier) { return Target(ref: ref, ring: nil) }
        guard let keys, let info = RingInfo.verified(userInfo, keys: keys) else { return nil }
        return Target(ref: info.ref, ring: info)
    }

    /// The answer an action stands for; nil for a tap (or an empty reply, which `handle` ignores).
    nonisolated static func response(action: String, text: String?) -> InboxResponse? {
        switch action {
        case InboxNotifier.Action.allow: return .allow(scope: InboxPolicy.scopeOnce, until: nil)
        case InboxNotifier.Action.deny, InboxNotifier.Action.skip: return .decline
        case InboxNotifier.Action.reply:
            guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return .choose(choice: nil, choices: nil, text: t, values: nil)
        default: return nil
        }
    }

    /// Whether the banner goes after this outcome: the Inbox accepted the answer, or the request was already closed or expired.
    nonisolated static func removesBanner(_ o: InboxAnswerOutcome) -> Bool {
        switch o {
        case .accepted, .closed: true
        case .refused(let r): r == InboxReason.closed || r == InboxReason.expired
        case .unavailable: false
        }
    }

    /// Holds a background-task assertion while the answer travels (iOS started the app in the background for the action), and removes
    /// the banner only once the Inbox took the answer or the request had ended.
    static func respond(_ t: Target, _ response: InboxResponse, time: any BackgroundTimeProviding,
                        answer: @escaping @MainActor (Target, InboxResponse) async -> InboxAnswerOutcome,
                        removeBanner: @MainActor () -> Void) async -> InboxAnswerOutcome {
        let box = AssertionBox()
        let id = time.beginTask(name: "chat.anet.hi.inbox.answer", expiration: { Task { @MainActor in box.end() } })
        box.set(id.map { i in { time.endTask(i) } })
        let out = await answer(t, response)
        if removesBanner(out) { removeBanner() }
        box.end()
        return out
    }

    /// Ends the assertion once, whether the answer or the expiration gets there first.
    final class AssertionBox {
        private var finish: (() -> Void)?
        private var ended = false
        func set(_ f: (() -> Void)?) { if ended { f?() } else { finish = f } }
        func end() { ended = true; let f = finish; finish = nil; f?() }
    }

    /// The background-time API; replaced by tests.
    static var backgroundTime: any BackgroundTimeProviding = UIKitBackgroundTime()

    /// A notification of an Inbox was answered or tapped. Allow and Deny come from a remote surface (`via` `notification`): the client
    /// refuses to allow high risk there (its category offers no Allow), and the Inbox refuses it again (`remote_surface`). A ring's
    /// request is answered from its verified fields when the Vault does not hold it yet, at once and without a sync.
    static func handle(identifier: String, userInfo: [AnyHashable: Any], action: String, text: String?) async {
        guard let t = target(identifier: identifier, userInfo: userInfo, keys: InboxNotifier.ringKeys()) else { return }
        guard let response = response(action: action, text: text) else {
            guard action != InboxNotifier.Action.reply, !t.ref.isEmpty else { return }
            // Tapped: open the item itself (the app is coming to the front; its own poll takes over). ia-spec 3.9.
            let store = (HarnessHost.shared.inboxClient ?? center?.client)?.store
            let ref = tapRef(t, held: { store?.request($0) != nil })
            if let open { open(tapRoute(ref)) } else { HiRuntime.shared.pendingRoute = pendingTapRoute(ref) }
            return
        }
        guard let client = HarnessHost.shared.inboxClient ?? center?.client else { return }
        let out = await respond(t, response, time: backgroundTime, answer: { t, r in
            if let info = t.ring, let a = info.ask {
                let ask = InboxRingAsk(inboxKey: info.inbox, id: a.id, type: a.type, form: a.form, risk: a.risk, deny: a.deny, free: a.free, expires: a.expires)
                return await client.answer(ring: ask, r, surface: .notification, background: true)
            }
            return await client.answer(t.ref, r, surface: .notification, background: true)
        }, removeBanner: {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
        })
        inboxLog.info("notification answer \(String(describing: out), privacy: .public) ring=\(t.ring != nil, privacy: .public)")
        center?.reload()
    }

    /// The reference a tap opens. A close ring may stand for the approval or the question of its request id (`RingInfo.refs`): the one
    /// the Vault holds wins, else the reference the ring names.
    nonisolated static func tapRef(_ t: Target, held: (String) -> Bool) -> String {
        guard let refs = t.ring?.refs, refs.count > 1 else { return t.ref }
        return refs.first(where: held) ?? t.ref
    }

    /// Where a tapped Inbox notification goes (ia-spec 3.9): a request opens through `MenuState.openRequest` (its task with the request in
    /// view, or All requests with it); a task or a session opens the task.
    static func tapRoute(_ ref: String) -> ShellRoute {
        InboxRefs.isInbox(request: ref) ? .request(ref) : .open(.task(ref))
    }

    /// The same, as the string route `AppModel.onActive` reads when the app model was not there yet (`PendingRoute`).
    static func pendingTapRoute(_ ref: String) -> String {
        InboxRefs.isInbox(request: ref) ? "inbox.request:" + ref : "inbox.task:" + ref
    }
}

/// Local notifications of the Inbox (4.2). With previews off (`notify.previews`, shared with the extension) the text is generic: what
/// kind of thing waits, never an agent's or a computer's name, a task's text or a request's title. With previews on (the default since
/// ANet Hi 0.3.1, owner decision 2026-12-24; iOS's own Show Previews still guards the lock screen) a request's notice names its agent and
/// shows its text, with every control or format character replaced (design "Audible push" 3.4).
/// Identifiers are `chat.anet.hi.inbox.<request or task ref>`: a later one for the same item replaces the earlier, and a decided or
/// expired request withdraws its own, and the ring the extension delivered for it (verified `anet.ref`).
nonisolated struct InboxNotifier: InboxNotifying {
    static let prefix = "chat.anet.hi.inbox."

    enum Category {
        /// Low or medium risk: Allow once (device unlocked) and Deny.
        static let approval = "chat.anet.hi.inbox.cat.approval"
        /// High risk or raw private content: Deny only. Allowing needs the app (press and hold).
        static let approvalHigh = "chat.anet.hi.inbox.cat.approval.high"
        /// A question that takes free text: Reply and Skip.
        static let questionText = "chat.anet.hi.inbox.cat.question.text"
        /// Any other question: Skip; answering happens in the app.
        static let question = "chat.anet.hi.inbox.cat.question"
        /// A result or an agent's message: no actions.
        static let task = "chat.anet.hi.inbox.cat.task"
    }

    enum Action {
        static let allow = "chat.anet.hi.inbox.allow"
        static let deny = "chat.anet.hi.inbox.deny"
        static let reply = "chat.anet.hi.inbox.reply"
        static let skip = "chat.anet.hi.inbox.skip"
    }

    static func ref(_ identifier: String) -> String? {
        guard identifier.hasPrefix(prefix) else { return nil }
        let r = String(identifier.dropFirst(prefix.count))
        return r.isEmpty ? nil : r
    }

    /// The category of a notice: the only place an Allow action can appear. As for a ring (design "Audible push" 4.3.5 and 4.3.6): an
    /// approval offers Allow only when previews are on and the banner shows the whole request (`complete`, nothing folded or replaced),
    /// the risk is below 2 and it is not a plan; otherwise Deny only.
    static func category(_ n: InboxNotice) -> String {
        switch n.kind {
        case .approval, .approvalHigh:
            let shown = n.summary.map(Self.shown)
            let clipped = !n.complete || shown?.changed != false
            return RingCategory.forRequest(type: "approval", form: n.form ?? "", risk: n.kind == .approvalHigh ? 2 : n.risk, free: 0, clipped: clipped,
                                           previews: n.summary != nil)
        case .question: return n.acceptsText ? Category.questionText : Category.question
        case .result, .message: return Category.task
        }
    }

    /// A summary as a banner shows it: white space folded to single spaces, then every control or format character replaced by U+FFFD
    /// (`InboxRing.text`). `changed`: the banner would not show the text as it is.
    nonisolated static func shown(_ s: String) -> (text: String, changed: Bool) {
        let folded = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let r = InboxRing.text(folded)
        return (r.text, r.replaced || folded != s)
    }

    static func body(_ n: InboxNotice) -> String {
        switch n.kind {
        case .approval: n.risk >= 2 ? V4.node("inbox.notify.high") : V4.node("inbox.notify.approval")
        case .approvalHigh: V4.node("inbox.notify.high")
        case .question: V4.node("inbox.notify.question")
        case .result: V4.node("inbox.notify.result")
        case .message: V4.node("inbox.notify.message")
        }
    }

    /// The words of a notice (ia-spec 3.9). With previews on (`summary` set; the lock screen shows it), the title names the task's agent
    /// and the body is "{kind} · {summary}". Without previews, as today: the generic title and the kind of thing that waits.
    static func content(_ n: InboxNotice) -> (title: String, body: String) {
        let generic = V4.node("inbox.notify.title")
        guard let raw = n.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return (generic, body(n)) }
        let summary = shown(raw).text
        let agent = shown((n.agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)).text
        let title = agent.isEmpty ? generic : agent
        return (title, String(format: hiL("notify.request"), locale: .hi, kindWord(n), summary))
    }

    /// The kind of a notice in one word (the shared vocabulary of ia-spec 6.1).
    static func kindWord(_ n: InboxNotice) -> String {
        switch n.kind {
        case .approval, .approvalHigh: hiL("Approval")
        case .question: hiL("Question")
        case .result, .message: hiL("Task")
        }
    }

    /// Both answering actions need the device unlocked: an answer is signed by this phone's node, and an Allow is a decision.
    static func categories() -> Set<UNNotificationCategory> {
        let allow = UNNotificationAction(identifier: Action.allow, title: V4.node("inbox.action.allow"), options: [.authenticationRequired])
        let deny = UNNotificationAction(identifier: Action.deny, title: V4.node("inbox.action.deny"), options: [.authenticationRequired, .destructive])
        let skip = UNNotificationAction(identifier: Action.skip, title: V4.node("inbox.action.skip"), options: [.authenticationRequired])
        let reply = UNTextInputNotificationAction(identifier: Action.reply, title: V4.node("inbox.action.reply"), options: [.authenticationRequired],
                                                  textInputButtonTitle: V4.node("inbox.action.send"), textInputPlaceholder: V4.node("inbox.answer.placeholder"))
        return [
            UNNotificationCategory(identifier: Category.approval, actions: [allow, deny], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.approvalHigh, actions: [deny], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.questionText, actions: [reply, skip], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.question, actions: [skip], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.task, actions: [], intentIdentifiers: []),
        ]
    }

    /// Registers the categories (at launch and when the client attaches, so the action titles follow the app's language).
    static func registerCategories() { UNUserNotificationCenter.current().setNotificationCategories(categories()) }

    private var center: UNUserNotificationCenter { .current() }

    private func allowed() async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    func post(_ n: InboxNotice) async {
        guard await allowed() else { return }
        let c = UNMutableNotificationContent()
        let words = Self.content(n)
        c.title = words.title
        c.body = words.body
        c.sound = nil
        c.categoryIdentifier = Self.category(n)
        c.threadIdentifier = "chat.anet.hi.inbox"
        c.interruptionLevel = n.urgent ? .timeSensitive : .active
        c.userInfo = ["anet.ref": n.ref]
        try? await center.add(UNNotificationRequest(identifier: Self.prefix + n.ref, content: c, trigger: nil))
    }

    /// The app's own notices for `refs`, and the rings the extension delivered for them (their verified `anet.ref`). Never for a request
    /// only because the Vault does not know it: the callers withdraw what was seen closed, answered, cancelled or expired (4.3.8).
    func withdraw(refs: [String]) async {
        let ids = refs.map { Self.prefix + $0 }
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard let keys = Self.ringKeys() else { return }
        let delivered = await center.deliveredNotifications().map { ($0.request.identifier, $0.request.content.userInfo) }
        let rings = Self.ringIdentifiers(delivered, refs: Set(refs), keys: keys)
        if !rings.isEmpty { center.removeDeliveredNotifications(withIdentifiers: rings) }
    }

    /// The delivered rings among `delivered` whose verified reference is one of `refs` (a close ring stands for both forms of its request,
    /// `RingInfo.refs`).
    nonisolated static func ringIdentifiers(_ delivered: [(String, [AnyHashable: Any])], refs: Set<String>, keys: RingKeyStore) -> [String] {
        delivered.compactMap { id, info in
            guard !id.hasPrefix(prefix), let r = RingInfo.verified(info, keys: keys), !refs.isDisjoint(with: r.refs) else { return nil }
            return id
        }
    }

    /// The ring keys the extension holds (the shared group); nil in a build without it.
    nonisolated static func ringKeys() -> RingKeyStore? { NotifyShared.accessGroup().map { RingKeyStore(accessGroup: $0) } }
}
