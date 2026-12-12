import Foundation
import ANetNode

/// The foreground channels of the node (connectivity v2 7.3 phase K1): the push WebSocket to the home hub and the watch channel for
/// this phone's own sends. Opened when the app becomes active, closed before it enters the background; background wakes keep the
/// drain by `POST /relay/poll` unchanged. `doorbell` yields whenever pushed mail was decided or acked, and when the channel goes up
/// or down, so the app runs its turn then instead of on a timer.
public final class NodeForegroundChannel: @unchecked Sendable {
    let push: PushClient
    let watch: WatchClient
    public let doorbell: AsyncStream<Void>
    private let bell: AsyncStream<Void>.Continuation
    private let lock = NSLock()
    private var forward: Task<Void, Never>?
    private var refresher: Task<Void, Never>?
    private var liveFlag = false

    init(node: ANetNode, dialer: WebSocketDialer = URLSessionWebSocketDialer(), timing: PushTiming = PushTiming(), watchTiming: WatchTiming = WatchTiming()) {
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
    deinit { forward?.cancel(); refresher?.cancel() }

    /// True while the hub's push channel carries this phone's mailbox.
    public var isLive: Bool { lock.withLock { liveFlag } }

    public func open() async {
        await push.start()
        await watch.start()
        let w = watch
        let t = Task { while !Task.isCancelled { await w.refresh(); try? await Task.sleep(nanoseconds: 2_000_000_000) } }
        lock.withLock { refresher?.cancel(); refresher = t }
    }

    /// Synchronous part of leaving the foreground: the node stops trusting the push channel at once.
    public func markClosing() {
        lock.withLock { liveFlag = false }
        push.markClosing()
    }

    public func close() async {
        lock.withLock { refresher?.cancel(); refresher = nil; liveFlag = false }
        await watch.stop()
        await push.stop()
    }
}

extension NodeController {
    /// The foreground channels over this node (one per process; the app opens and closes it with the scene).
    public func foregroundChannel() -> NodeForegroundChannel { NodeForegroundChannel(node: node) }
}
