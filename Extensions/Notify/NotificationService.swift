import ANetNotify
import Foundation
import OSLog
import UserNotifications

private let notifyLog = Logger(subsystem: "chat.anet.hi", category: "notify")

/// Tier T1 of design 18 section 1.2, and the ring tier of ANet Inbox 0.4.1 (design 18, "Rings").
///
/// A ring push (`anet.s`, `anet.c`) carries a body sealed by a paired ANet Inbox under a key only this phone and that Inbox hold. The
/// extension opens it with the keys the app shares in the keychain group, without any network call, and words the banner in the app's
/// language: its sound, interruption level, category, thread and authenticated references (`RingRun`). Before it hands the content over
/// it records the ring in the App Group ledger and removes a notice of the app's own for the same item.
///
/// Any other alert push from the relay carries only two localisation keys and `mutable-content`; for it the extension polls the hub with
/// the phone's own signing key, opens the sealed envelopes with its epoch keys and replaces the generic text with the sender's name and
/// the kind of message (`NotifyRun`), and clears any category or `anet.*` member the payload set. It never acknowledges mail (the app owns
/// the journal), keeps 20 of the ~30 s the system grants, and on any failure delivers the generic text.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    private var current: UNMutableNotificationContent?
    private var work: Task<Void, Never>?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        notifyLog.info("notify start")                                   // proof the extension ran; nothing about the push
        let base = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        lock.withLock { handler = contentHandler; current = base }
        let language = NotifyShared.language()
        if RingRun.isRing(request.content.userInfo) {
            ring(request, base, language: language)
            return
        }
        // Until the poll answers, the generic words are already in place: the system's own timeout shows them.
        Self.apply(NotifyStrings.content(NotifyPlan(title: .app, body: .generic), language: language), to: base)
        let url = NotifyShared.container()?.appendingPathComponent(NotifyShared.snapshotFile)
        let keys = SharedKeyStore(accessGroup: NotifyShared.accessGroup())
        let task = Task { [weak self] in
            let o = await NotifyRun.run(snapshotURL: url, keys: keys, language: language, deadline: Date().addingTimeInterval(NotifyRun.budget))
            notifyLog.info("notify result \(o.detail.logText, privacy: .public)")        // a count or a reason code: never a name, a key or text
            self?.deliver { Self.apply((o.title, o.body), to: $0) }
        }
        lock.withLock { work = task }
    }

    /// A ring: opened locally, so no deadline is near. The words that fit every ring are in place first, in case the system gives up.
    private func ring(_ request: UNNotificationRequest, _ base: UNMutableNotificationContent, language: String?) {
        Self.apply(RingRun.placeholder(userInfo: request.content.userInfo, language: language), to: base)
        let group = NotifyShared.accessGroup()
        let out = RingRun.open(userInfo: request.content.userInfo, keys: group.map { RingKeyStore(accessGroup: $0) },
                               inboxes: RingInboxes.read(from: RingInboxes.url()), ledger: RingLedger.shared(), previews: RingPrefs.previews(),
                               language: language, now: Date(), identifier: request.identifier)
        notifyLog.info("ring result \(out.detail, privacy: .public)")                       // the kind or a reason code: never a key, a name or text
        if !out.removeLocal.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: out.removeLocal) }
        deliver { Self.apply(out, to: $0) }
    }

    /// The system is about to give up: deliver what there is (the generic words, or the named ones if they just arrived).
    override func serviceExtensionTimeWillExpire() {
        lock.withLock { work }?.cancel()
        deliver { _ in }
    }

    private func deliver(_ edit: (UNMutableNotificationContent) -> Void) {
        let (h, c): (((UNNotificationContent) -> Void)?, UNMutableNotificationContent?) = lock.withLock {
            let r = (handler, current); handler = nil; return r          // once: the handler may be called a single time
        }
        guard let h, let c else { return }
        edit(c)
        h(c)
    }

    static func apply(_ words: (title: String, body: String), to c: UNMutableNotificationContent) {
        c.title = words.title
        c.body = words.body
        c.subtitle = ""
        c.categoryIdentifier = ""
        c.userInfo = NotifyRun.scrub(c.userInfo)
        if c.threadIdentifier.isEmpty { c.threadIdentifier = "anet" }
    }

    static func apply(_ o: RingRun.Output, to c: UNMutableNotificationContent) {
        c.title = o.title
        c.subtitle = o.subtitle
        c.body = o.body
        c.sound = o.sound ? .default : nil
        c.interruptionLevel = switch o.level {
        case .passive: .passive
        case .active: .active
        case .timeSensitive: .timeSensitive
        }
        c.categoryIdentifier = o.category
        c.threadIdentifier = o.thread
        c.userInfo = o.userInfo
    }
}

extension NotifyRun.Detail {
    var logText: String {
        switch self { case .opened(let n): "opened \(n)"; case .generic(let why): "generic \(why)" }
    }
}
