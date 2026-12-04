import Foundation
import HiCore
import OSLog

private nonisolated let cardLog = Logger(subsystem: "chat.anet.hi", category: "cards")

/// The transfer side the painter needs (the background `URLSession` in the app; a recorder in tests).
nonisolated protocol CardTransfer: AnyObject, Sendable {
    /// A generation request whose body is a file. `taskDescription` = card id. A retry is a new task with `earliestBegin`.
    func upload(_ request: URLRequest, fromFile: URL, cardID: String, earliestBegin: Date?)
    /// The second GET for a `url` response.
    func download(_ request: URLRequest, cardID: String)
    func cancel(cardID: String)
    func cancelAll()
    /// Card ids of the tasks the system still holds.
    func liveCardIDs(_ done: @escaping @Sendable ([String]) -> Void)
}

/// Every accepted paint is handed here at once (doc 31 section 3.2, D4). Completion (decode, red mute, HEIC, Vault write) runs in the
/// session delegate, without any UI, so a background relaunch finishes the card. Not `@MainActor`.
///
/// Never logged: the key, the Authorization header, the moment, the scene. Logged (debug): card id, palette, duration, bytes, failure.
/// Accepted risk until the relay: nsurlsessiond keeps each pending request, with its Authorization header, until the task runs.
nonisolated final class CardPainterSession: NSObject, @unchecked Sendable {
    static let shared = CardPainterSession()
    static let identifier = "chat.anet.hi.cards"

    struct Environment: Sendable {
        var cards: @Sendable () -> CardVault?
        var key: @Sendable () -> String?
        var client: @Sendable () -> GravitexClient?
        var jobs: URL
        var now: @Sendable () -> Date
        var keyRejected: @Sendable () -> Void

        static let production = Environment(
            cards: { CardPainterSession.openVault() },
            key: { CardKey.shared.activeKey() },
            client: { CardKey.client },
            jobs: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("CardJobs", isDirectory: true),
            now: { Date() },
            keyRejected: { CardKey.shared.markRejected() })
    }

    private let lock = NSLock()
    private var env: Environment
    private var transfer: (any CardTransfer)?
    private var backgroundCompletion: (@Sendable () -> Void)?
    private var started: [String: Date] = [:]
    private var activated = false

    init(env: Environment = .production, transfer: (any CardTransfer)? = nil) {
        self.env = env
        self.transfer = transfer
        super.init()
    }

    /// The painter's own connection to the Vault database (a background relaunch has no `AppModel`).
    private static let vaultBox = VaultBox()
    private final class VaultBox: @unchecked Sendable {
        let lock = NSLock()
        var cards: CardVault?
    }
    static func openVault() -> CardVault? {
        vaultBox.lock.withLock {
            if let c = vaultBox.cards { return c }
            guard let dir = try? HiPaths.vaultDirectory(), let v = try? Vault(directory: dir) else { return nil }
            let c = CardVault(vault: v)
            vaultBox.cards = c
            return c
        }
    }

    // MARK: lifecycle

    /// `application(_:didFinishLaunchingWithOptions:)`, before any UI, also on a background relaunch: reconnects the background session,
    /// then hands back anything the system lost.
    func activate() {
        let first: Bool = lock.withLock { defer { activated = true }; return !activated }
        guard first else { return }
        if lock.withLock({ transfer }) == nil {
            let t = BackgroundTransfer(delegate: self)
            lock.withLock { transfer = t }
        }
        try? FileManager.default.createDirectory(at: env.jobs, withIntermediateDirectories: true)
        reconcile()
    }

    /// `application(_:handleEventsForBackgroundURLSession:completionHandler:)`: called once the last event is handled and written.
    func attach(_ completion: @escaping @Sendable () -> Void) {
        activate()
        lock.withLock { backgroundCompletion = completion }
    }

    /// At activate and on every foreground: rows in `painting` with no live task (a force-quit cancels them) are handed over again, the
    /// body rebuilt from the DB row (Caches may have been purged); `.resp` files without a row are deleted. Also sweeps purged items.
    func reconcile() {
        guard let t = lock.withLock({ transfer }), let cards = env.cards() else { return }
        cards.sweep()
        t.liveCardIDs { [weak self] live in
            guard let self else { return }
            let alive = Set(live)
            for row in cards.paintingRows() where !alive.contains(row.id) { self.enqueue(row) }
            let ids = Set(cards.allRows().map(\.id))
            for f in (try? FileManager.default.contentsOfDirectory(at: self.env.jobs, includingPropertiesForKeys: nil)) ?? [] {
                let id = f.deletingPathExtension().lastPathComponent
                if !ids.contains(id) { try? FileManager.default.removeItem(at: f) }
            }
        }
    }

    // MARK: hand-off (synchronous: called inside the store's atomic section)

    /// Writes `Caches/CardJobs/<id>.json` (prompt only, no key) and starts an upload task. Synchronous, no `await`.
    func enqueue(_ row: CardVault.Row, earliestBegin: Date? = nil) {
        guard let t = lock.withLock({ transfer }) else { return }
        guard let client = env.client(), let key = env.key() else {
            fail(row.id, .key)
            return
        }
        do {
            try FileManager.default.createDirectory(at: env.jobs, withIntermediateDirectories: true)
            let body = bodyURL(row.id)
            try write(client.body(scene: row.scene, palette: row.palette), to: body)
            try? FileManager.default.removeItem(at: respURL(row.id))
            lock.withLock { started[row.id] = env.now() }
            t.upload(client.request(key: key), fromFile: body, cardID: row.id, earliestBegin: earliestBegin)
            cardLog.debug("card \(row.id, privacy: .public) queued palette=\(row.palette.rawValue, privacy: .public) retry=\(row.retries, privacy: .public)")
        } catch {
            fail(row.id, .decode)
        }
    }

    func cancel(_ cardID: String) {
        lock.withLock { transfer }?.cancel(cardID: cardID)
        removeJob(cardID)
    }

    /// Switch off or "Remove all cards": every task of the session, and `Caches/CardJobs/`.
    func cancelAll() {
        lock.withLock { transfer }?.cancelAll()
        try? FileManager.default.removeItem(at: env.jobs)
    }

    // MARK: delegate events (also driven by tests)

    func didReceive(_ data: Data, cardID: String) {
        let url = respURL(cardID)
        try? FileManager.default.createDirectory(at: env.jobs, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? write(data, to: url)
        }
    }

    /// One finished task. Generation: parse, then decode or retry or fail. Download: the bytes are the picture.
    func didComplete(cardID: String, isDownload: Bool, status: Int?, headers: [String: String], downloaded: Data?, error: (any Error)?) {
        guard let cards = env.cards(), let row = cards.row(cardID) else { removeJob(cardID); return }
        // A removed card (its task was cancelled) or one no longer painting: nothing to do.
        guard row.state == .painting, row.removedAt == nil else { removeJob(cardID); return }
        if let error {
            let f = GravitexClient.failure(for: error)
            if f == .cancelled { removeJob(cardID); return }
            retryOrFail(row, f, retryAfter: nil)
            return
        }
        if isDownload {
            guard let status, (200...299).contains(status), let d = downloaded, !d.isEmpty else { retryOrFail(row, status.map { $0 >= 500 ? .server : .decode } ?? .offline, retryAfter: nil); return }
            finish(row, png: d)
            return
        }
        let body = (try? Data(contentsOf: respURL(cardID))) ?? Data()
        switch GravitexClient.parse(status: status ?? 0, headers: headers, body: body) {
        case .image(let png): finish(row, png: png)
        case .url(let u):
            guard let client = env.client(), let key = env.key(), let t = lock.withLock({ transfer }) else { fail(cardID, .key); return }
            t.download(client.downloadRequest(u, key: key), cardID: cardID)
        case .failure(let f, let after): retryOrFail(row, f, retryAfter: after)
        }
    }

    /// `urlSessionDidFinishEvents(forBackgroundURLSession:)`: every event of this launch has been handled and written.
    func didFinishEvents() {
        let c: (@Sendable () -> Void)? = lock.withLock { defer { backgroundCompletion = nil }; return backgroundCompletion }
        if let c { DispatchQueue.main.async { c() } }
    }

    // MARK: outcomes

    private func finish(_ row: CardVault.Row, png: Data) {
        guard let cards = env.cards() else { return }
        do {
            let out = try CardImage.process(png)
            try cards.storeImage(row.id, data: out.data, fileExtension: out.fileExtension, now: env.now())
            let secs = lock.withLock { started.removeValue(forKey: row.id) }.map { Int(env.now().timeIntervalSince($0)) } ?? -1
            cardLog.debug("card \(row.id, privacy: .public) ready palette=\(row.palette.rawValue, privacy: .public) seconds=\(secs, privacy: .public) bytes=\(out.data.count, privacy: .public)")
            removeJob(row.id)
            cards.postChange()
        } catch {
            fail(row.id, .decode)
        }
    }

    private func retryOrFail(_ row: CardVault.Row, _ f: CardFailure, retryAfter: TimeInterval?) {
        guard let cards = env.cards() else { return }
        if let delay = GravitexClient.nextDelay(after: f, retriesDone: row.retries, retryAfter: retryAfter) {
            _ = try? cards.noteRetry(row.id, now: env.now())
            cardLog.debug("card \(row.id, privacy: .public) retry after \(Int(delay), privacy: .public) s failure=\(f.rawValue, privacy: .public)")
            var r = row; r.retries += 1
            enqueue(r, earliestBegin: env.now().addingTimeInterval(delay))
            return
        }
        fail(row.id, f)
    }

    private func fail(_ cardID: String, _ f: CardFailure) {
        guard let cards = env.cards() else { return }
        try? cards.setState(cardID, .failed, failure: f, now: env.now())
        if f == .key { env.keyRejected() }
        cardLog.debug("card \(cardID, privacy: .public) failed \(f.rawValue, privacy: .public)")
        removeJob(cardID)
        cards.postChange()
    }

    // MARK: files

    func bodyURL(_ id: String) -> URL { env.jobs.appendingPathComponent(id + ".json") }
    func respURL(_ id: String) -> URL { env.jobs.appendingPathComponent(id + ".resp") }

    private func removeJob(_ id: String) {
        try? FileManager.default.removeItem(at: bodyURL(id))
        try? FileManager.default.removeItem(at: respURL(id))
    }

    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}

// MARK: - The background URLSession

/// `URLSessionConfiguration.background`: one connection at a time (the system runs them one by one; no app-side queue), 150 s idle
/// (generation is silent for up to about 70 s), 24 h resource timeout (the system waits for the network; no `NWPathMonitor`).
nonisolated final class BackgroundTransfer: NSObject, CardTransfer, URLSessionDataDelegate, URLSessionDownloadDelegate, @unchecked Sendable {
    private weak var painter: CardPainterSession?
    private var session: URLSession!

    init(delegate: CardPainterSession) {
        painter = delegate
        super.init()
        let c = URLSessionConfiguration.background(withIdentifier: CardPainterSession.identifier)
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        c.httpMaximumConnectionsPerHost = 1
        c.timeoutIntervalForRequest = 150
        c.timeoutIntervalForResource = 86_400
        // Nothing of a request (its Authorization header included) may land in Caches/Cache.db or the cookie store.
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        session = URLSession(configuration: c, delegate: self, delegateQueue: q)
    }

    func upload(_ request: URLRequest, fromFile: URL, cardID: String, earliestBegin: Date?) {
        let t = session.uploadTask(with: request, fromFile: fromFile)
        t.taskDescription = cardID
        if let earliestBegin { t.earliestBeginDate = earliestBegin }
        t.resume()
    }

    func download(_ request: URLRequest, cardID: String) {
        let t = session.downloadTask(with: request)
        t.taskDescription = cardID
        t.resume()
    }

    func cancel(cardID: String) {
        session.getAllTasks { tasks in for t in tasks where t.taskDescription == cardID { t.cancel() } }
    }

    func cancelAll() { session.getAllTasks { tasks in tasks.forEach { $0.cancel() } } }

    func liveCardIDs(_ done: @escaping @Sendable ([String]) -> Void) {
        session.getAllTasks { tasks in done(tasks.filter { $0.state != .canceling && $0.state != .completed }.compactMap(\.taskDescription)) }
    }

    // URLSessionDataDelegate
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let id = dataTask.taskDescription else { return }
        painter?.didReceive(data, cardID: id)
    }

    // URLSessionDownloadDelegate: the file only lives during this call.
    private var downloads: [Int: Data] = [:]
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        downloads[downloadTask.taskIdentifier] = try? Data(contentsOf: location)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let id = task.taskDescription else { return }
        let http = task.response as? HTTPURLResponse
        var headers: [String: String] = [:]
        for (k, v) in http?.allHeaderFields ?? [:] { if let k = k as? String, let v = v as? String { headers[k] = v } }
        let isDownload = task is URLSessionDownloadTask
        let data = downloads.removeValue(forKey: task.taskIdentifier)
        painter?.didComplete(cardID: id, isDownload: isDownload, status: http?.statusCode, headers: headers, downloaded: data, error: error)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        painter?.didFinishEvents()
    }
}
