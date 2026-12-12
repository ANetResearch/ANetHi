import ANetWire
import Foundation

public protocol NotifyHTTP: Sendable {
    func post(_ url: URL, headers: [String: String], body: [UInt8], timeout: TimeInterval) async throws -> (status: Int, body: [UInt8])
}

/// One ephemeral session, no cache, no cookies, no redirects: the same posture as the node's `URLSessionHubTransport`.
public final class URLSessionNotifyHTTP: NotifyHTTP, @unchecked Sendable {
    private let session: URLSession
    public init() {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCredentialStorage = nil
        c.waitsForConnectivity = false
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        session = URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }
    final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest q: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    public func post(_ url: URL, headers: [String: String], body: [UInt8], timeout: TimeInterval) async throws -> (status: Int, body: [UInt8]) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = Data(body)
        let (data, resp) = try await session.data(for: req)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, Array(data.prefix(4 << 20)))
    }
}

/// One waiting message as the extension may know it: what kind and from whom. Never the text (the extension shows none of it).
public struct PeekedMessage: Equatable, Sendable {
    public enum Kind: String, Sendable { case task, message, status, result, other }
    public var kind: Kind
    public var fromAID: String
    public init(kind: Kind, fromAID: String) { self.kind = kind; self.fromAID = fromAID }

    /// An ANet Inbox's wake is a delegation that holds nothing to show (`InboxWake`): it is never announced as a task.
    static func kind(of type: String, body: [UInt8] = []) -> Kind {
        switch type {
        case MessageType.delegate: InboxWake.isWake(delegateBody: body) ? .other : .task
        case MessageType.message: .message
        case MessageType.status: .status
        case MessageType.result: .result
        default: .other
        }
    }
}

public enum PeekError: Error, Equatable, Sendable { case noKeys, badURL, hub(Int, String), badAnswer, deadline }

/// Tier T1 of design 18 section 1.2: read the mailbox, open the sealed envelopes with the phone's own keys, say who wrote and what kind.
/// It NEVER acks and never writes anything the app relies on: the app owns the journal, so everything the extension saw is still in the
/// mailbox when the app drains. It does not verify the sender's signature (no KEL here): a name shown is "who the message says it is
/// from", and tapping the notification opens the app, which verifies. Time is bounded by `deadline` and the HTTP timeout.
public struct MailPeek: Sendable {
    public var snapshot: NotifySnapshot
    public var signSeed: [UInt8]
    public var ring: [[UInt8]: EncKeyPair]
    public var http: any NotifyHTTP
    public var now: @Sendable () -> UInt64

    /// The current key state (0 before the hub witnessed the AID, 1 after) comes from the snapshot: the extension has no KEL. A wrong
    /// value makes the hub refuse and the extension falls back to generic text.
    public init(snapshot: NotifySnapshot, signSeed: [UInt8], ring: [[UInt8]: EncKeyPair], http: any NotifyHTTP = URLSessionNotifyHTTP(),
                now: @escaping @Sendable () -> UInt64 = { UInt64(max(0, Date().timeIntervalSince1970 * 1000)) }) {
        self.snapshot = snapshot; self.signSeed = signSeed; self.ring = ring; self.http = http; self.now = now
    }

    public static let limit = 20

    public func peek(deadline: Date) async throws -> [PeekedMessage] {
        guard !ring.isEmpty, signSeed.count == 32 else { throw PeekError.noKeys }
        guard var comps = URLComponents(string: snapshot.hubURL), comps.host != nil else { throw PeekError.badURL }
        comps.percentEncodedPath = "/relay/poll"
        guard let url = comps.url else { throw PeekError.badURL }
        let timeout = min(12, deadline.timeIntervalSinceNow - 1)
        guard timeout >= 1 else { throw PeekError.deadline }
        let body = Array(#"{"limit":\#(Self.limit)}"#.utf8)
        let signer = SeedSigner(aid: snapshot.aid, keyStateSeq: snapshot.keyStateSeq, seed: signSeed)
        // One retry when the hub's per-signer time floor is above `now` (the app signed a request a moment ago): sign above it.
        var ts = now()
        var answer: (status: Int, body: [UInt8])?
        for attempt in 0..<2 {
            let h = try RelayAuth.sign(action: RelayAction.poll, hubAID: snapshot.hubAID, ts: ts, method: "POST", pathAndQuery: "/relay/poll", body: body, signer: signer)
            var headers = ["Content-Type": "application/json", "X-ANet-Wire": String(Limits.wireVersion)]
            for (k, v) in h.fields { headers[k] = v }
            let r = try await http.post(url, headers: headers, body: body, timeout: max(1, min(timeout, deadline.timeIntervalSinceNow - 1)))
            answer = r
            if r.status == 401, attempt == 0, let o = try? JSONSerialization.jsonObject(with: Data(r.body)) as? [String: Any], (o["reason"] as? String) == "ts_stale" {
                let floor = (o["floor"] as? NSNumber)?.uint64Value ?? ts
                ts = max(ts, floor) + 1
                continue
            }
            break
        }
        guard let r = answer else { throw PeekError.badAnswer }
        guard (200..<300).contains(r.status) else {
            let reason = (try? JSONSerialization.jsonObject(with: Data(r.body)) as? [String: Any])?["reason"] as? String ?? ""
            throw PeekError.hub(r.status, String(reason.prefix(30)))
        }
        guard let j = try? JSONSerialization.jsonObject(with: Data(r.body)) as? [String: Any], let arr = j["messages"] as? [[String: Any]] else { throw PeekError.badAnswer }
        var out: [PeekedMessage] = []
        let lookup: EpochKeyLookup = { [ring] kid in ring[kid] }
        for m in arr {
            guard let es = m["envelope"] as? String, let env = B64URL.decodeStrict(es) else { continue }
            guard let opened = try? Envelope.open(env, selfAID: snapshot.aid, ring: lookup) else { continue }
            if opened.outer.exp != nil { continue }                     // one-shot envelopes are never answered by the node: not announced
            out.append(PeekedMessage(kind: PeekedMessage.kind(of: opened.inner.type, body: opened.inner.body), fromAID: opened.inner.from))
        }
        return out
    }
}
