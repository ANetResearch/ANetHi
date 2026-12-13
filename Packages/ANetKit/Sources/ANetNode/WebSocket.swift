import Foundation

// The WebSocket transport of the hub's push and watch channels (connectivity v2 sections 3.1.2 and 3.2). A protocol so that the
// channels are tested with scripted connections; the production dialer is `URLSessionWebSocketTask` on an ephemeral session of its own
// per connection (no cookies, cache, credentials or shared TLS tickets with the HTTP sessions), never following a redirect.

public enum WSMessage: Sendable, Equatable { case text([UInt8]), binary([UInt8]) }

public enum WSError: Error, Sendable, Equatable {
    /// The upgrade was answered with this HTTP status instead of 101 (`Retry-After` in seconds when the hub sent one).
    case upgrade(status: Int, retryAfter: TimeInterval?)
    /// The hub did not select the offered subprotocol.
    case subprotocol
    case network(String)
    case timeout
    /// The connection is closed, with the close code the peer sent (0 when none was received).
    case closed(code: Int)
    case hostNotAllowed(String)
}

public protocol WebSocketConnection: AnyObject, Sendable {
    func send(_ text: [UInt8]) async throws
    /// The next message; throws `WSError.closed` once the connection is closed.
    func receive() async throws -> WSMessage
    /// A WebSocket Ping; returns when the Pong arrives, throws `WSError.timeout` after `timeout`.
    func ping(timeout: TimeInterval) async throws
    /// Sends a Close frame with `code` and releases the connection. Idempotent.
    func close(code: Int)
}

public protocol WebSocketDialer: Sendable {
    /// Opens a connection: `GET url` with `Sec-WebSocket-Protocol: subprotocol` and `headers`; returns once the hub answered 101 with the
    /// same subprotocol. `maxMessageBytes` bounds a received message.
    func connect(url: URL, subprotocol: String, headers: [String: String], maxMessageBytes: Int, timeout: TimeInterval) async throws -> any WebSocketConnection
}

/// `URLSessionWebSocketTask` behind `WebSocketDialer`.
public final class URLSessionWebSocketDialer: WebSocketDialer, @unchecked Sendable {
    private let allowedHosts: Set<String>?

    /// `allowedHosts`: when set, a URL with another host fails before anything leaves the process (the test guard of spec 8.2).
    public init(allowedHosts: Set<String>? = nil) { self.allowedHosts = allowedHosts }

    public func connect(url: URL, subprotocol: String, headers: [String: String], maxMessageBytes: Int, timeout: TimeInterval) async throws -> any WebSocketConnection {
        guard let scheme = url.scheme?.lowercased(), scheme == "wss" || scheme == "ws", let host = url.host?.lowercased() else { throw WSError.network("not a ws or wss URL") }
        if let allowed = allowedHosts, !allowed.contains(host) { throw WSError.hostNotAllowed(host) }
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCredentialStorage = nil
        c.waitsForConnectivity = false
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        c.timeoutIntervalForRequest = timeout
        let delegate = Opener()
        let session = URLSession(configuration: c, delegate: delegate, delegateQueue: nil)
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue(subprotocol, forHTTPHeaderField: "Sec-WebSocket-Protocol")
        let task = session.webSocketTask(with: req)
        task.maximumMessageSize = maxMessageBytes
        let proto: String?
        do { proto = try await delegate.open(task, timeout: timeout) }
        catch { session.invalidateAndCancel(); throw error }
        guard proto == subprotocol else {
            task.cancel(with: .protocolError, reason: nil); session.invalidateAndCancel()
            throw WSError.subprotocol
        }
        return URLSessionWebSocketConnection(task: task, session: session)
    }

    /// Resumes once: when the upgrade completes (`didOpenWithProtocol`) or fails (`didCompleteWithError`, with the HTTP status if any).
    final class Opener: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<String?, Error>?
        private var done = false

        func open(_ task: URLSessionWebSocketTask, timeout: TimeInterval) async throws -> String? {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<String?, Error>) in
                lock.withLock { cont = c }
                task.resume()
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self, weak task] in
                    if self?.finish(.failure(WSError.timeout)) == true { task?.cancel() }
                }
            }
        }

        @discardableResult
        private func finish(_ r: Result<String?, Error>) -> Bool {
            let c: CheckedContinuation<String?, Error>? = lock.withLock {
                if done { return nil }
                done = true
                defer { cont = nil }
                return cont
            }
            guard let c else { return false }
            c.resume(with: r)
            return true
        }

        func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol p: String?) { finish(.success(p)) }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let http = task.response as? HTTPURLResponse, http.statusCode != 101 {
                let ra = (http.value(forHTTPHeaderField: "Retry-After")).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                finish(.failure(WSError.upgrade(status: http.statusCode, retryAfter: ra)))
                return
            }
            if let e = error as? URLError, e.code == .timedOut { finish(.failure(WSError.timeout)); return }
            finish(.failure(WSError.network(error.map { "\(($0 as NSError).code)" } ?? "closed")))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
}

final class URLSessionWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let session: URLSession
    private let lock = NSLock()
    private var closed = false

    init(task: URLSessionWebSocketTask, session: URLSession) { self.task = task; self.session = session }

    func send(_ text: [UInt8]) async throws {
        do { try await task.send(.string(String(decoding: text, as: UTF8.self))) }
        catch { throw mapped(error) }
    }

    func receive() async throws -> WSMessage {
        do {
            switch try await task.receive() {
            case .string(let s): return .text(Array(s.utf8))
            case .data(let d): return .binary(Array(d))
            @unknown default: return .binary([])
            }
        } catch { throw mapped(error) }
    }

    func ping(timeout: TimeInterval) async throws {
        let gate = OnceGate()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            task.sendPing { err in if gate.take() { if let err { c.resume(throwing: WSError.network("\((err as NSError).code)")) } else { c.resume() } } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if gate.take() { c.resume(throwing: WSError.timeout) } }
        }
    }

    func close(code: Int) {
        let first: Bool = lock.withLock { if closed { return false }; closed = true; return true }
        guard first else { return }
        task.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure, reason: nil)
        session.finishTasksAndInvalidate()
    }

    private func mapped(_ error: Error) -> WSError {
        if task.closeCode != .invalid { return .closed(code: task.closeCode.rawValue) }
        if lock.withLock({ closed }) { return .closed(code: 0) }
        return .network("\((error as NSError).code)")
    }

    deinit { close(code: 1001) }
}

/// Lets exactly one of several racing completions through.
final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func take() -> Bool { lock.withLock { if used { return false }; used = true; return true } }
}
