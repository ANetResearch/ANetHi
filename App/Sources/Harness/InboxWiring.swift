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
        c.onPairedChange = { [weak push] _ in push?.inboxPairingChanged() }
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

    /// A notification of an Inbox was answered or tapped. Allow and Deny come from a remote surface (`via` `notification`): the client
    /// refuses to allow high risk there (its category offers no Allow), and the Inbox refuses it again (`remote_surface`).
    static func handle(identifier: String, action: String, text: String?) async {
        guard let ref = InboxNotifier.ref(identifier) else { return }
        let response: InboxResponse
        switch action {
        case InboxNotifier.Action.allow: response = .allow(scope: InboxPolicy.scopeOnce, until: nil)
        case InboxNotifier.Action.deny, InboxNotifier.Action.skip: response = .decline
        case InboxNotifier.Action.reply:
            guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return }
            response = .choose(choice: nil, choices: nil, text: t, values: nil)
        default:
            // Tapped: open the item itself (the app is coming to the front; its own poll takes over). ia-spec 3.9.
            if let open { open(tapRoute(ref)) } else { HiRuntime.shared.pendingRoute = pendingTapRoute(ref) }
            return
        }
        guard let client = HarnessHost.shared.inboxClient ?? center?.client else { return }
        let out = await client.answer(ref, response, surface: .notification, background: true)
        inboxLog.info("notification answer \(String(describing: out), privacy: .public)")
        center?.reload()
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

/// Local notifications of the Inbox (4.2). The text is generic, as for every notification of this app (spec 4.1a item 5): what kind of
/// thing waits, never an agent's or a computer's name, a task's text or a request's title, because the lock screen shows it.
/// Identifiers are `chat.anet.hi.inbox.<request or task ref>`: a later one for the same item replaces the earlier, and a decided or
/// expired request withdraws its own.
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

    /// The category of a notice: the only place an Allow action can appear, and never for high risk.
    static func category(_ n: InboxNotice) -> String {
        switch n.kind {
        case .approval: n.risk >= 2 ? Category.approvalHigh : Category.approval
        case .approvalHigh: Category.approvalHigh
        case .question: n.acceptsText ? Category.questionText : Category.question
        case .result, .message: Category.task
        }
    }

    static func body(_ n: InboxNotice) -> String {
        switch category(n) {
        case Category.approval: V4.node("inbox.notify.approval")
        case Category.approvalHigh: V4.node("inbox.notify.high")
        case Category.question, Category.questionText: V4.node("inbox.notify.question")
        default: n.kind == .result ? V4.node("inbox.notify.result") : V4.node("inbox.notify.message")
        }
    }

    /// The words of a notice (ia-spec 3.9). With previews on (`summary` set; the lock screen shows it), the title names the task's agent
    /// and the body is "{kind} · {summary}". Without previews, as today: the generic title and the kind of thing that waits.
    static func content(_ n: InboxNotice) -> (title: String, body: String) {
        let generic = V4.node("inbox.notify.title")
        guard let summary = n.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty else { return (generic, body(n)) }
        let agent = (n.agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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
        try? await center.add(UNNotificationRequest(identifier: Self.prefix + n.ref, content: c, trigger: nil))
    }

    func withdraw(refs: [String]) async {
        let ids = refs.map { Self.prefix + $0 }
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
}
