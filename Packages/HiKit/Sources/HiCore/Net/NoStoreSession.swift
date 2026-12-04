import Foundation

/// The URLSession for requests that carry a credential (LLM keys): ephemeral, no URL cache, no cookies, no credential store.
/// `URLSession.shared` writes requests, Authorization header included, into Library/Caches/<bundle>/Cache.db; this one never
/// touches disk. Found by the doc 31 key-hygiene check (requests.md, "Cards (doc 31)").
public enum NoStoreSession {
    public static let shared: URLSession = URLSession(configuration: configuration())

    public static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        return c
    }
}
