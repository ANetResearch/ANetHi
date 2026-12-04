import Foundation
import HiCore

/// One finished HTTP exchange for the web tools (round 5): status, the headers the tools read, and at most `maxBytes` of the body.
public struct WebResponse: Sendable, Equatable {
    public var status: Int
    /// Lower-cased header names.
    public var headers: [String: String]
    public var body: Data
    /// The body was cut at `maxBytes`.
    public var truncated: Bool
    /// After redirects.
    public var finalURL: URL?
    public init(status: Int, headers: [String: String] = [:], body: Data, truncated: Bool = false, finalURL: URL? = nil) {
        self.status = status; self.headers = headers; self.body = body; self.truncated = truncated; self.finalURL = finalURL
    }
}

/// The web tools' only road to the network. Injectable so tests and the simulator E2E never touch it.
public typealias WebTransport = @Sendable (_ request: URLRequest, _ maxBytes: Int) async throws -> WebResponse

public enum WebHTTP {
    /// The production transport: `NoStoreSession` (ephemeral, no URL cache, no cookies, no credential store). Task cancellation (pause,
    /// stop, iOS suspending the app) cancels the request.
    public static func urlSessionTransport(_ session: URLSession = NoStoreSession.shared) -> WebTransport {
        { request, maxBytes in
            let (bytes, resp) = try await session.bytes(for: request)
            let http = resp as? HTTPURLResponse
            var headers: [String: String] = [:]
            for (k, v) in http?.allHeaderFields ?? [:] { if let k = k as? String, let v = v as? String { headers[k.lowercased()] = v } }
            var body = Data()
            body.reserveCapacity(min(maxBytes, 256 * 1024))
            var truncated = false
            var chunk = [UInt8]()
            chunk.reserveCapacity(16 * 1024)
            for try await b in bytes {
                chunk.append(b)
                if chunk.count == 16 * 1024 {
                    body.append(contentsOf: chunk); chunk.removeAll(keepingCapacity: true)
                    if body.count >= maxBytes { truncated = true; break }
                    try Task.checkCancellation()
                }
            }
            if !truncated { body.append(contentsOf: chunk) }
            if body.count > maxBytes { body = body.prefix(maxBytes); truncated = true }
            return WebResponse(status: http?.statusCode ?? 0, headers: headers, body: body, truncated: truncated, finalURL: http?.url)
        }
    }
}
