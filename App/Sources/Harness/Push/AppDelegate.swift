import ANetNotify
import Foundation
import HiCore
import OSLog
import UIKit
import UserNotifications

private nonisolated let wakeLog = Logger(subsystem: "chat.anet.hi", category: "push")

/// The UIKit hooks push needs and SwiftUI's `App` does not offer: the device token callbacks, the silent-push wake, and the
/// notification centre delegate (design 18 section 7.3). Everything here forwards to `PushCenter` and `PushWake`.
final class ANetHiAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        InboxNotifier.registerCategories()          // ANet Inbox notification actions (4.2)
        #if DEBUG
        // Push e2e (scripts/push-e2e.sh perm): ask for notification permission at launch, so a UI test can tap Allow once.
        if ProcessInfo.processInfo.arguments.contains("-HiAskNotifications") {
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) }
        }
        #endif
        PushCenter.shared.appLaunched()
        // Watercolor cards (doc 31 3.2): the painter's background session reconnects before any UI, also on a background relaunch.
        CardPainterSession.shared.activate()
        return true
    }

    /// A card finished painting while the app was not running: the painter completes it without UI, then calls `completionHandler`.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == CardPainterSession.identifier else { completionHandler(); return }
        nonisolated(unsafe) let done = completionHandler
        CardPainterSession.shared.attach { done() }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushCenter.shared.tokenArrived(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushCenter.shared.registrationFailed(error)
    }

    /// A background push, or an alert push with `content-available` while the app runs. About 30 s: `PushWake` holds itself to 25.
    /// The handler is answered exactly once, whatever happens.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        // The kind of push and the app state only: never the payload (it is content-free anyway) or a token.
        wakeLog.info("remote notification received wake=\(PushWake.isWake(userInfo), privacy: .public) state=\(application.applicationState.rawValue, privacy: .public)")
        #if DEBUG
        print("PUSH remote notification received wake=\(PushWake.isWake(userInfo)) state=\(application.applicationState.rawValue)")
        #endif
        guard PushWake.isWake(userInfo) else { completionHandler(.noData); return }
        PushWakeHost.handle(completion: completionHandler)
    }

    // MARK: notification centre

    /// A notification while the app is open. A relay push is not shown (the app is polling and shows what came) and starts a wake; a
    /// reminder the person set is shown, because they asked for it at this time; the harness's own "waiting" notices are not shown, the app
    /// already shows what is waiting. Before this delegate existed iOS showed none of them in the foreground.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let kind = ForegroundNotice.classify(identifier: notification.request.identifier, isRemote: notification.request.trigger is UNPushNotificationTrigger)
        wakeLog.info("notification in the foreground kind=\(String(describing: kind), privacy: .public)")
        // A ring shown nothing in front made no sound: its ledger entry says so, and the burst rule does not silence the next ring.
        if kind == .push { ForegroundNotice.ringNotSounded(notification.request.content.userInfo) }
        if kind == .push { await MainActor.run { PushWakeHost.handle(completion: { _ in }) } }
        return kind.presentation
    }

    /// The person tapped a notification: the app is in front now and its own poll takes over; for a relay push the wake only makes it sooner.
    /// An ANet Inbox notification may carry an answer (Allow once, Deny, Reply, Skip): `InboxWiring` sends it with `via` `notification`.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let req = response.notification.request
        let isRemote = req.trigger is UNPushNotificationTrigger
        // The app's own Inbox notice, or a ring (its references are used only when their MAC verifies; otherwise it only opens the app).
        if InboxNotifier.ref(req.identifier) != nil || (isRemote && RingInfo.read(req.content.userInfo) != nil) {
            let id = req.identifier, action = response.actionIdentifier
            let text = (response as? UNTextInputNotificationResponse)?.userText
            await InboxWiring.handle(identifier: id, userInfo: req.content.userInfo, action: action, text: text)
            if !isRemote { return }
        }
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let route = ForegroundNotice.tapRoute(identifier: req.identifier) {
            await MainActor.run { NotificationTapRouter.open(route) }
            return
        }
        guard ForegroundNotice.classify(identifier: req.identifier, isRemote: req.trigger is UNPushNotificationTrigger) == .push else { return }
        await MainActor.run { PushWakeHost.handle(completion: { _ in }) }
    }
}

/// What a notification that arrives while the app is open is, and whether it is shown (pure, so it is a unit test).
nonisolated enum ForegroundNotice: Equatable, Sendable {
    case push, reminder, harness, other

    static func classify(identifier: String, isRemote: Bool) -> ForegroundNotice {
        if isRemote { return .push }
        if identifier.hasPrefix("chat.anet.hi.reminder.") { return .reminder }        // SystemReminderScheduler.prefix
        if identifier.hasPrefix("chat.anet.hi.notify.") { return .harness }          // LocalNotifier.Id
        if identifier.hasPrefix(InboxNotifier.prefix) { return .harness }            // ANet Inbox: the app shows the request itself
        return .other
    }

    /// A ring that arrived while the app is in front (`willPresent` shows remote notifications not at all).
    static func ringNotSounded(_ userInfo: [AnyHashable: Any], ledger: RingLedger? = RingLedger.shared()) {
        guard let info = RingInfo.read(userInfo), !info.msg.isEmpty else { return }
        ledger?.markNotSounded(inbox: info.inbox, id: info.msg)
    }

    var presentation: UNNotificationPresentationOptions {
        switch self {
        case .push, .harness: []
        case .reminder: [.banner, .list, .sound]
        case .other: [.banner, .list]
        }
    }

    /// Where a tapped harness notice goes (ia-spec 3.9), as a `PendingRoute` string: every harness notice (an approval, requests
    /// waiting, the due check) opens Home. Inbox notifications are routed by `InboxWiring`; other
    /// notifications keep the system's default (the app opens where it was).
    static func tapRoute(identifier: String) -> String? {
        // ia-spec 3.9: every harness notice (LocalNotifier.Id: waiting, approval, floor) opens Home, where Needs you lists the request.
        if identifier.hasPrefix("chat.anet.hi.notify.") { return "home" }
        return nil
    }
}

/// Applies a tapped notification's route: through the app model's shell route when it is there, else through the runtime's pending
/// route, which `AppModel.onActive` reads (`PendingRoute`).
@MainActor
enum NotificationTapRouter {
    static func open(_ route: String) {
        if let open = InboxWiring.open, let r = PendingRoute.shellRoute(route) { open(r) } else { HiRuntime.shared.pendingRoute = route }
    }
}

/// Glue between the system and `PushWake`: the runtime, the background-time expiry and the quiesce rule.
@MainActor
enum PushWakeHost {
    static func handle(completion: @escaping (UIBackgroundFetchResult) -> Void) {
        // The system documents the fetch completion handler as callable from any thread; it is called exactly once through `box`.
        nonisolated(unsafe) let done = completion
        let app = UIApplication.shared
        let background = app.applicationState != .active
        let rt = HarnessHost.shared.runtime()
        // One finisher: the expiration handler, our timer and the work all go through it.
        let time = UIKitBackgroundTime()
        let box = TaskBox()
        let id = time.beginTask(name: "chat.anet.hi.pushwake", expiration: { rt?.expireNow(); box.finish(.failed) })
        box.setFinish { result in
            if let id { Task { @MainActor in time.endTask(id) } }
            wakeLog.info("wake answered \(String(describing: result), privacy: .public) background=\(background, privacy: .public)")
            #if DEBUG
            print("PUSH wake answered \(result) background=\(background)")      // evidence for the simulator run; never a token or an AID
            #endif
            done(result.fetchResult)
        }
        PushWake.run(
            wake: { deadline in
                guard let rt else { return nil }
                await rt.start()
                return await rt.wake(reason: .notification, deadline: deadline)
            },
            expire: { rt?.expireNow() },
            settle: { if background, let rt { await rt.engine.quiesce() } },
            finish: { box.finish($0) })
    }

    /// Answers once, whichever of the paths gets there first.
    nonisolated final class TaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private var fin: (@Sendable (PushWakeResult) -> Void)?
        func setFinish(_ f: @escaping @Sendable (PushWakeResult) -> Void) { lock.withLock { fin = f } }
        func finish(_ r: PushWakeResult) {
            let f: (@Sendable (PushWakeResult) -> Void)? = lock.withLock { if done { return nil }; done = true; return fin }
            f?(r)
        }
    }
}

extension PushWakeResult {
    nonisolated var fetchResult: UIBackgroundFetchResult {
        switch self { case .newData: .newData; case .noData: .noData; case .failed: .failed }
    }
}
