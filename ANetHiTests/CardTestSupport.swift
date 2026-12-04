import Foundation
import HiCore
@testable import ANetHi

/// Shared doubles for the cards tests (doc 31 6.1).
nonisolated final class CardClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t: Date
    init(_ t: Date) { self.t = t }
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
    func set(_ d: Date) { lock.withLock { t = d } }
}

/// Records what the painter hands to the system.
nonisolated final class FakeTransfer: CardTransfer, @unchecked Sendable {
    struct Upload { var cardID: String; var body: Data?; var earliestBegin: Date?; var authorized: Bool }
    private let lock = NSLock()
    private var _uploads: [Upload] = []
    private var _downloads: [String] = []
    private var _cancelled: [String] = []
    var live: [String] = []
    /// When set, `liveCardIDs` holds its answer until `answerLive()` (the real one answers later, on the delegate queue).
    var holdLive = false
    private var held: [@Sendable ([String]) -> Void] = []
    func answerLive() { let h = lock.withLock { defer { held = [] }; return held }; for d in h { d(live) } }
    var uploads: [Upload] { lock.withLock { _uploads } }
    var downloads: [String] { lock.withLock { _downloads } }
    var cancelled: [String] { lock.withLock { _cancelled } }

    func upload(_ request: URLRequest, fromFile: URL, cardID: String, earliestBegin: Date?) {
        let u = Upload(cardID: cardID, body: try? Data(contentsOf: fromFile), earliestBegin: earliestBegin,
                       authorized: request.value(forHTTPHeaderField: "Authorization") != nil)
        lock.withLock { _uploads.append(u) }
    }
    func download(_ request: URLRequest, cardID: String) { lock.withLock { _downloads.append(cardID) } }
    func cancel(cardID: String) { lock.withLock { _cancelled.append(cardID) } }
    func cancelAll() { lock.withLock { _cancelled.append("*") } }
    func liveCardIDs(_ done: @escaping @Sendable ([String]) -> Void) {
        if holdLive { lock.withLock { held.append(done) } } else { done(live) }
    }
}

nonisolated enum CardTestFixtures {
    static func vault() throws -> CardVault {
        let v = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("cards-app-\(UUID())"))
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return CardVault(vault: v, calendar: c)
    }

    /// A small PNG (the service's b64 answer).
    static func pngBase64Response() -> Data {
        let side = 64
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.66, green: 0.83, blue: 0.82, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let png = UIImage(cgImage: ctx.makeImage()!).pngData()!
        return Data(#"{"data":[{"b64_json":"\#(png.base64EncodedString())"}]}"#.utf8)
    }

    static func painter(cards: CardVault, clock: CardClock, transfer: FakeTransfer, rejected: @escaping @Sendable () -> Void = {}) -> CardPainterSession {
        let jobs = FileManager.default.temporaryDirectory.appendingPathComponent("card-jobs-\(UUID())", isDirectory: true)
        let env = CardPainterSession.Environment(cards: { cards }, key: { "test-key-not-real" }, client: { GravitexClient(baseURL: "https://img.example", model: nil) },
                                                 jobs: jobs, now: { clock.now }, keyRejected: rejected)
        return CardPainterSession(env: env, transfer: transfer)
    }

    static func request(_ id: String, item: String, explicit: Bool = false) -> CardPaintRequest {
        CardPaintRequest(cardID: id, itemID: item, scene: "a jar of brushes beside a sheet of wet paper", title: "A small idea", kind: .idea, palette: .harbor,
                         explicit: explicit, language: "en")
    }
}

import UIKit
