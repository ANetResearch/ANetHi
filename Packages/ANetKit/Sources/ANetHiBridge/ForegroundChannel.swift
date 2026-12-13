import Foundation
import ANetNode

/// The foreground channels of the node (connectivity v2 7.3 phase K1): the push WebSocket to every mailbox hub (the home hub and each
/// standby hub holding a registration) and the watch channel for this phone's own sends. Opened when the app becomes active, closed
/// before it enters the background; background wakes keep the drain by `POST /relay/poll` unchanged. `doorbell` yields whenever
/// pushed mail was decided or acked, and when a channel goes up or down, so the app runs its turn then instead of on a timer.
///
/// `open` and `close` may arrive out of order (the app returns to the foreground before the close of the last stay ran): a close only
/// acts while no later `open` asked for the channels, so a quick return never leaves push off.
public final class NodeForegroundChannel: @unchecked Sendable {
    let node: ANetNode
    let dialer: WebSocketDialer
    let timing: PushTiming
    let push: PushClient
    let watch: WatchClient
    public let doorbell: AsyncStream<Void>
    private let bell: AsyncStream<Void>.Continuation
    private let lock = NSLock()
    private var forward: Task<Void, Never>?
    private var refresher: Task<Void, Never>?
    private var liveFlag = false
    private var wantOpen = false
    private var standbys: [String: (client: PushClient, forward: Task<Void, Never>)] = [:]
    private let serial = SerialQueue()

    init(node: ANetNode, dialer: WebSocketDialer = URLSessionWebSocketDialer(), timing: PushTiming = PushTiming(), watchTiming: WatchTiming = WatchTiming()) {
        self.node = node; self.dialer = dialer; self.timing = timing
        push = PushClient(node: node, dialer: dialer, timing: timing)
        watch = WatchClient(node: node, dialer: dialer, timing: watchTiming)
        (doorbell, bell) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let events = push.events
        forward = Task { [weak self] in
            for await e in events {
                guard let self else { return }
                switch e {
                case .live: self.lock.withLock { self.liveFlag = true }
                case .down: self.lock.withLock { self.liveFlag = false }
                case .mail: break
                }
                self.bell.yield()
            }
        }
    }
    deinit {
        forward?.cancel(); refresher?.cancel()
        for s in standbys.values { s.forward.cancel() }
    }

    /// True while the home hub's push channel carries this phone's mailbox.
    public var isLive: Bool { lock.withLock { liveFlag } }

    /// The standby hubs whose push channels run now (tests, diagnostics).
    public var standbyChannels: [String] { lock.withLock { Array(standbys.keys).sorted() } }

    public func open() async {
        lock.withLock { wantOpen = true }
        await serial.run { [self] in
            guard lock.withLock({ wantOpen }) else { return }
            await push.start()
            for c in lock.withLock({ standbys.values.map(\.client) }) { await c.start() }   // a quick return: they carry the mailbox again
            await watch.start()
            await syncStandbys()
            let t = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    await self.watch.refresh()
                    await self.serial.run { await self.syncStandbys() }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            lock.withLock { refresher?.cancel(); refresher = t }
        }
    }

    /// Synchronous part of leaving the foreground: the node stops trusting every push channel at once.
    public func markClosing() {
        lock.withLock { liveFlag = false; wantOpen = false }
        push.markClosing()
    }

    public func close() async {
        await serial.run { [self] in
            // a later open() asked for the channels: this close is from the last stay and does nothing
            guard !lock.withLock({ wantOpen }) else { return }
            push.markClosing()
            let (r, sb) = lock.withLock { () -> (Task<Void, Never>?, [String: (client: PushClient, forward: Task<Void, Never>)]) in
                let r = refresher; refresher = nil; liveFlag = false
                let s = standbys; standbys = [:]
                return (r, s)
            }
            r?.cancel()
            await watch.stop()
            await push.stop()
            for s in sb.values { s.forward.cancel(); await s.client.stop() }
        }
    }

    /// One push client per standby hub that holds a registration; a hub that no longer does loses its client.
    private func syncStandbys() async {
        guard lock.withLock({ wantOpen }) else { return }
        let want = Set(await node.standbyHubs())
        let have = lock.withLock { Set(standbys.keys) }
        for aid in have.subtracting(want) {
            if let s = lock.withLock({ standbys.removeValue(forKey: aid) }) { s.forward.cancel(); await s.client.stop() }
        }
        for aid in want.subtracting(have) {
            let c = PushClient(node: node, dialer: dialer, timing: timing, standby: aid)
            let events = c.events, b = bell
            let f = Task { for await _ in events { b.yield() } }
            lock.withLock { standbys[aid] = (c, f) }
            await c.start()
        }
    }
}

/// Runs async operations one after another, in the order they were submitted.
actor SerialQueue {
    private var tail: Task<Void, Never>?
    func run(_ op: @escaping @Sendable () async -> Void) async {
        let prev = tail
        let t = Task { await prev?.value; await op() }
        tail = t
        await t.value
    }
}

extension NodeController {
    /// The foreground channels over this node (one per process; the app opens and closes it with the scene).
    public func foregroundChannel() -> NodeForegroundChannel { NodeForegroundChannel(node: node) }
}
