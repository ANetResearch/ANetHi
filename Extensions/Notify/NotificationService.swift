import ANetNotify
import Foundation
import OSLog
import UserNotifications

private let notifyLog = Logger(subsystem: "chat.anet.hi", category: "notify")

/// Tier T1 of design 18 section 1.2. An alert push from the relay carries only two localisation keys and `mutable-content`; this extension
/// polls the hub with the phone's own signing key (shared through a keychain access group), opens the sealed envelopes with its epoch keys
/// and replaces the generic text with the sender's name and the kind of message, in the app's language.
///
/// It never acknowledges mail (the app owns the journal), keeps 20 of the ~30 s the system grants, and on any failure delivers the generic
/// text. Everything it does is in `NotifyRun`, which is tested without UserNotifications.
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
        if c.threadIdentifier.isEmpty { c.threadIdentifier = "anet" }
    }
}

extension NotifyRun.Detail {
    var logText: String {
        switch self { case .opened(let n): "opened \(n)"; case .generic(let why): "generic \(why)" }
    }
}
