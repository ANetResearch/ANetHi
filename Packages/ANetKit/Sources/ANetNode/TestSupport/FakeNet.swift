#if DEBUG
import Foundation
import ANetWire

/// Several `FakeHub`s behind one transport and one dialer (DEBUG builds only), routed by the host of the request: the hubs of a test
/// federation at `https://<host>` with their push channels at `wss://<host>/v4/push`.
public final class FakeNet: HubTransport, WebSocketDialer, @unchecked Sendable {
    let hubs: [String: FakeHub]
    let push: [String: FakePushHub]
    private let lock = NSLock()
    private var down = Set<String>()

    public init(hubs: [String: FakeHub], push: [String: FakePushHub]) { self.hubs = hubs; self.push = push }

    /// A hub that answers nothing (connection refused) until it is set up again.
    public func setDown(_ host: String, _ v: Bool) { lock.withLock { if v { down.insert(host) } else { down.remove(host) } } }
    func isDown(_ host: String) -> Bool { lock.withLock { down.contains(host) } }

    public func send(_ request: HubRequest, base: URL) async throws -> HubResponse {
        guard let h = base.host?.lowercased(), let hub = hubs[h] else { throw HubTransportError.hostNotAllowed(base.host ?? "") }
        if isDown(h) { throw HubTransportError.network("connection refused") }
        return try await hub.send(request, base: base)
    }

    public func connect(url: URL, subprotocol: String, headers: [String: String], maxMessageBytes: Int, timeout: TimeInterval) async throws -> any WebSocketConnection {
        guard let h = url.host?.lowercased(), let p = push[h] else { throw WSError.hostNotAllowed(url.host ?? "") }
        if isDown(h) { throw WSError.network("connection refused") }
        return try await p.connect(url: url, subprotocol: subprotocol, headers: headers, maxMessageBytes: maxMessageBytes, timeout: timeout)
    }
}
#endif
