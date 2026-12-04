import Foundation
import HiCore

/// One finished HTTP exchange for the web tools (round 5): status, the headers the tools read, and at most the cap's bytes of the body.
public struct WebResponse: Sendable, Equatable {
    public var status: Int
    /// Lower-cased header names.
    public var headers: [String: String]
    public var body: Data
    /// The body was cut at the cap.
    public var truncated: Bool
    /// The URL that answered. The production transport never follows a redirect itself (`web_fetch` follows them hop by hop, checking each).
    public var finalURL: URL?
    public init(status: Int, headers: [String: String] = [:], body: Data, truncated: Bool = false, finalURL: URL? = nil) {
        self.status = status; self.headers = headers; self.body = body; self.truncated = truncated; self.finalURL = finalURL
    }
}

/// How many body bytes a request may download. A PDF cut short cannot be read, so it gets a larger cap than HTML or text, which is decoded
/// and stripped with regular expressions (a huge page would cost seconds of CPU and a memory spike in the background).
public struct WebByteCap: Sendable, Equatable {
    public var text: Int
    public var pdf: Int
    public init(text: Int, pdf: Int) { self.text = text; self.pdf = pdf }
    public static func uniform(_ n: Int) -> WebByteCap { WebByteCap(text: n, pdf: n) }

    /// The cap for a body of this type that starts with `head` (a PDF is recognised by its type or its `%PDF` magic; servers often send
    /// filings as `application/octet-stream`).
    public func limit(contentType: String, head: Data = Data()) -> Int {
        let t = contentType.lowercased()
        return t.contains("pdf") || head.starts(with: Data("%PDF".utf8)) ? pdf : text
    }
}

/// The web tools' only road to the network. Injectable so tests and the simulator E2E never touch it. A transport must NOT follow
/// redirects: it returns the 30x answer, and `web_fetch` decides whether to take the next hop.
public typealias WebTransport = @Sendable (_ request: URLRequest, _ cap: WebByteCap) async throws -> WebResponse

public enum WebHTTP {
    /// Ephemeral, no URL cache, no cookies, no credential store (`NoStoreSession.configuration()`), and redirects are never followed by
    /// URLSession: the request to a 30x's target would leave the phone before any check could run (a page can point at 192.168.1.1).
    public static let session: URLSession = URLSession(configuration: NoStoreSession.configuration(), delegate: NoRedirects(), delegateQueue: nil)

    final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// The production transport. Task cancellation (pause, stop, iOS suspending the app) cancels the request and the download.
    public static func urlSessionTransport(_ session: URLSession = WebHTTP.session) -> WebTransport {
        { request, cap in
            let (bytes, resp) = try await session.bytes(for: request)
            let http = resp as? HTTPURLResponse
            var headers: [String: String] = [:]
            for (k, v) in http?.allHeaderFields ?? [:] { if let k = k as? String, let v = v as? String { headers[k.lowercased()] = v } }
            let type = headers["content-type"] ?? ""
            var maxBytes = cap.limit(contentType: type)
            var body = Data()
            body.reserveCapacity(min(maxBytes, 256 * 1024))
            var truncated = false
            var chunk = [UInt8]()
            chunk.reserveCapacity(16 * 1024)
            var sniffed = false
            for try await b in bytes {
                chunk.append(b)
                if !sniffed, body.isEmpty, chunk.count == 4 { sniffed = true; maxBytes = cap.limit(contentType: type, head: Data(chunk)) }
                if chunk.count == 16 * 1024 {
                    body.append(contentsOf: chunk); chunk.removeAll(keepingCapacity: true)
                    if body.count >= maxBytes { truncated = true; break }
                    try Task.checkCancellation()
                }
            }
            if !truncated { body.append(contentsOf: chunk) }
            if body.count > maxBytes { body = body.prefix(maxBytes); truncated = true }
            return WebResponse(status: http?.statusCode ?? 0, headers: headers, body: body, truncated: truncated, finalURL: http?.url ?? request.url)
        }
    }
}
