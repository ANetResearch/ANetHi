import Foundation
import UserNotifications

/// Local notifications of the harness (spec 4.1a item 5). The text is generic: a count, or "something is waiting". Never a peer
/// name, task text or approval title, because the lock screen shows it. The permission is asked only by `requestAuthorization()`,
/// which the `bg.remind` switch calls when the user turns it on; every other path just does nothing without it.
nonisolated struct LocalNotifier: WakeNotifying {
    enum Id {
        static let waiting = "chat.anet.hi.notify.waiting"
        static let approval = "chat.anet.hi.notify.approval"
        static let floor = "chat.anet.hi.notify.floor"
    }

    /// Resolved strings, injected so the type has no dependency on the string tables (and tests can pass fixed text).
    struct Texts: Sendable {
        var waitingOne: @Sendable () -> String
        var waitingMany: @Sendable (Int) -> String
        var approval: @Sendable () -> String
        var due: @Sendable () -> String
    }

    let texts: Texts
    private var center: UNUserNotificationCenter { .current() }

    init(texts: Texts) { self.texts = texts }

    /// Called when the user turns `bg.remind` on. Returns whether notifications are allowed afterwards.
    @discardableResult func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    private func allowed() async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    func notifyWaiting(count: Int) async {
        guard count > 0 else { return }
        await post(id: Id.waiting, body: count == 1 ? texts.waitingOne() : texts.waitingMany(count), trigger: nil)
    }

    func notifyApprovalWaiting() async {
        await post(id: Id.approval, body: texts.approval(), trigger: nil)
    }

    func scheduleFloor(at date: Date) async {
        let secs = max(5, date.timeIntervalSinceNow)
        await post(id: Id.floor, body: texts.due(), trigger: UNTimeIntervalNotificationTrigger(timeInterval: secs, repeats: false))
    }

    func clearFloor() async { center.removePendingNotificationRequests(withIdentifiers: [Id.floor]) }

    private func post(id: String, body: String, trigger: UNNotificationTrigger?) async {
        guard await allowed() else { return }
        let c = UNMutableNotificationContent()
        c.body = body
        c.sound = nil
        c.threadIdentifier = "chat.anet.hi.harness"
        // Same identifier replaces the previous one: two refreshes do not stack two banners.
        try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
    }
}
