import ANetWire
import Foundation

/// The whole job of the Notification Service Extension, without UserNotifications so it can be tested: read what the app shared, peek at
/// the mailbox within the budget, and say what the notification should show. Any failure at any step ends in the generic text, never in
/// silence and never in a wait past `deadline`.
public enum NotifyRun {
    public enum Detail: Equatable, Sendable {
        case opened(Int)                  // envelopes opened (text names the sender and kind when it can)
        case generic(String)              // why the generic text: no_snapshot, no_keys, locked, entitlement, hub_401, timeout, ...
    }

    public struct Output: Equatable, Sendable {
        public var title: String
        public var body: String
        public var detail: Detail
    }

    /// The extension keeps this long of the ~30 s the system grants (design 18 section 1.2), so the generic text is always delivered in time.
    public static let budget: TimeInterval = 20

    public static func run(snapshotURL: URL?, keys: SharedKeyStore, http: any NotifyHTTP = URLSessionNotifyHTTP(), language: String?, deadline: Date,
                           now: @escaping @Sendable () -> UInt64 = { UInt64(max(0, Date().timeIntervalSince1970 * 1000)) }) async -> Output {
        func out(_ plan: NotifyPlan, _ d: Detail) -> Output {
            let c = NotifyStrings.content(plan, language: language)
            return Output(title: c.title, body: c.body, detail: d)
        }
        let generic = NotifyPlan(title: .app, body: .generic)
        guard let snapshotURL, let snap = NotifySnapshot.read(from: snapshotURL) else { return out(generic, .generic("no_snapshot")) }
        let seed: Data?, ring: [[UInt8]: EncKeyPair]
        do {
            seed = try keys.get(KeyMirror.signName)
            ring = try KeyMirror.ring(from: keys)
        } catch SharedKeyError.protectedDataUnavailable { return out(generic, .generic("locked")) }
        catch SharedKeyError.missingEntitlement { return out(generic, .generic("entitlement")) }
        catch { return out(generic, .generic("keys")) }
        guard let seed, seed.count == 32, !ring.isEmpty else { return out(generic, .generic("no_keys")) }
        let peek = MailPeek(snapshot: snap, signSeed: Array(seed), ring: ring, http: http, now: now)
        do {
            let items = try await withTimeout(until: deadline) { try await peek.peek(deadline: deadline) }
            let plan = NotifyText.plan(items, peers: snap.peers)
            return out(plan, plan == generic ? .generic("nothing_opened") : .opened(items.count))
        } catch PeekError.hub(let status, _) { return out(generic, .generic("hub_\(status)")) }
        catch PeekError.deadline { return out(generic, .generic("timeout")) }
        catch is TimedOut { return out(generic, .generic("timeout")) }
        catch { return out(generic, .generic("network")) }
    }

    struct TimedOut: Error {}

    /// The `userInfo` a generic (mailbox) notification keeps: without `anet` and every `anet.*` member a payload may have set, so that
    /// the app never acts on references it did not authenticate (only a ring's verified `userInfo` carries them, `RingInfo`).
    public static func scrub(_ userInfo: [AnyHashable: Any]) -> [AnyHashable: Any] {
        userInfo.filter { k, _ in
            guard let s = k as? String else { return true }
            return s != "anet" && !s.hasPrefix("anet.")
        }
    }

    /// Returns `op`'s answer, or throws `TimedOut` at `until`, whichever comes first (the HTTP timeout alone is not a promise).
    static func withTimeout<T: Sendable>(until: Date, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { g in
            g.addTask { try await op() }
            g.addTask {
                try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
                throw TimedOut()
            }
            defer { g.cancelAll() }
            guard let first = try await g.next() else { throw TimedOut() }
            return first
        }
    }
}
