import Foundation

/// 2 s, doubling, at most 60 s, three tries; `Retry-After` wins when it is longer (Doc12 s9.4).
public struct ProviderRetryPolicy: Sendable {
    public var maxTries = 3
    public var base: TimeInterval = 2
    public var cap: TimeInterval = 60
    public init() {}

    public func delay(afterAttempt n: Int, retryAfter: TimeInterval?) -> TimeInterval {
        let backoff = min(cap, base * pow(2, Double(max(0, n - 1))))
        return min(cap, max(backoff, retryAfter ?? 0))
    }

    /// 429 and 5xx retry; other statuses (401, 403, 400 ...) never do.
    public static func shouldRetry(status: Int) -> Bool { status == 429 || (500...599).contains(status) }

    public static func isOffline(_ e: any Error) -> Bool {
        guard let u = e as? URLError else { return false }
        switch u.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .timedOut: return true
        default: return false
        }
    }

    public static func retryAfter(_ header: String?) -> TimeInterval? {
        guard let h = header?.trimmingCharacters(in: .whitespaces), let v = TimeInterval(h), v >= 0 else { return nil }
        return v
    }
}
