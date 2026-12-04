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
    /// Card ids of every task the system still holds (any state: a finished task whose completion is still queued counts as live).
    /// `done` runs on the delegate queue, serialised with the delegate events, so a row it reads is past every event already queued.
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
    /// `urlSessionDidFinishEvents` arrived before `attach` handed over the completion (uptime), so `attach` calls it at once.
    private var eventsFinishedAt: TimeInterval?
    private var started: [String: Date] = [:]
    /// Hand-off sequence: every `enqueue` takes the next number; `reconcile` never re-sends a row handed off after it asked for the tasks.
    private var handoffSeq = 0
    private var handedOff: [String: Int] = [:]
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

    /// `application(_:didFinishLaunchingWithOptions:)`, before any UI, also on a background relaunch: reconnects the background session.
    /// No reconcile here: on a background relaunch the session is delivering the finished tasks' events right now, and a finished task
    /// is not "lost". `LiveCardStore` reconciles on every real foreground (`didBecomeActive`, also the first one after a cold launch).
    func activate() {
        let first: Bool = lock.withLock { defer { activated = true }; return !activated }
        guard first else { return }
        if lock.withLock({ transfer }) == nil {
            let t = BackgroundTransfer(delegate: self)
            lock.withLock { transfer = t }
        }
        try? FileManager.default.createDirectory(at: env.jobs, withIntermediateDirectories: true)
    }

    /// `application(_:handleEventsForBackgroundURLSession:completionHandler:)`: called once the last event is handled and written.
    /// If the events already finished (the session exists from launch and may drain before this call), the completion runs at once.
    func attach(_ completion: @escaping @Sendable () -> Void) {
        activate()
        let now = ProcessInfo.processInfo.systemUptime
        let runNow: Bool = lock.withLock {
            defer { eventsFinishedAt = nil }
            if let at = eventsFinishedAt, now - at < Self.finishedEventsWindow { return true }
            backgroundCompletion = completion
            return false
        }
        if runNow { DispatchQueue.main.async { completion() } }
    }

    /// How long a "finished events" with no completion yet waits for `attach` (a stale one must not release a later launch early).
    static let finishedEventsWindow: TimeInterval = 30

    /// On every foreground: rows in `painting` with no live task (a force-quit cancels them) are handed over again, the body rebuilt
    /// from the DB row (Caches may have been purged); job files without a row are deleted. Also sweeps purged items.
    /// The decision runs on the delegate queue (serialised with completions) and re-reads the rows there; a row handed off after the
    /// task list was asked for is never sent twice.
    func reconcile() {
        guard let t = lock.withLock({ transfer }), let cards = env.cards() else { return }
        cards.sweep()
        let asked = lock.withLock { handoffSeq }
        t.liveCardIDs { [weak self] live in
            guard let self else { return }
            let alive = Set(live)
            for row in cards.paintingRows() where !alive.contains(row.id) {
                let recent = self.lock.withLock { (self.handedOff[row.id] ?? 0) > asked }
                if !recent { self.enqueue(row) }
            }
            let ids = Set(cards.allRows().map(\.id))
            for f in (try? FileManager.default.contentsOfDirectory(at: self.env.jobs, includingPropertiesForKeys: nil)) ?? [] {
                if !ids.contains(Self.cardID(ofJobFile: f)) { try? FileManager.default.removeItem(at: f) }
            }
        }
    }

    // MARK: hand-off (synchronous: called inside the store's atomic section)

    /// Writes `Caches/CardJobs/<id>.json` (prompt only, no key) and starts an upload task. Synchronous, no `await`.
    /// Never touches a response file: each task writes its own (`<id>.<task>.resp`), so an earlier attempt's bytes stay its own.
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
            lock.withLock {
                started[row.id] = env.now()
                handoffSeq += 1
                handedOff[row.id] = handoffSeq
            }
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

    func didReceive(_ data: Data, cardID: String, task: Int = 0) {
        let url = respURL(cardID, task: task)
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
    func didComplete(cardID: String, task: Int = 0, isDownload: Bool, status: Int?, headers: [String: String], downloaded: Data?, error: (any Error)?) {
        // This task's response bytes are read once, here, and its file goes whatever happens next.
        let resp = respURL(cardID, task: task)
        let body = isDownload ? Data() : ((try? Data(contentsOf: resp)) ?? Data())
        try? FileManager.default.removeItem(at: resp)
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
        let now = ProcessInfo.processInfo.systemUptime
        let c: (@Sendable () -> Void)? = lock.withLock {
            defer { backgroundCompletion = nil }
            if backgroundCompletion == nil { eventsFinishedAt = now }
            return backgroundCompletion
        }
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

    /// The paint ended without a new picture. A card that already had one (Paint again) goes back to `ready` with it (a good picture
    /// is never lost to a failed repaint); a first paint becomes `failed`. `failure` is kept for the log either way.
    private func fail(_ cardID: String, _ f: CardFailure) {
        guard let cards = env.cards() else { return }
        try? cards.endPainting(cardID, failure: f, now: env.now())
        if f == .key { env.keyRejected() }
        cardLog.debug("card \(cardID, privacy: .public) failed \(f.rawValue, privacy: .public)")
        removeJob(cardID)
        cards.postChange()
    }

    // MARK: files

    func bodyURL(_ id: String) -> URL { env.jobs.appendingPathComponent(id + ".json") }
    /// One response file per task (`taskIdentifier`; tests use 0).
    func respURL(_ id: String, task: Int = 0) -> URL { env.jobs.appendingPathComponent("\(id).\(task).resp") }

    /// `<id>.json` and `<id>.<task>.resp` -> `<id>` (card ids have no dot).
    static func cardID(ofJobFile f: URL) -> String { String(f.lastPathComponent.prefix { $0 != "." }) }

    private func removeJob(_ id: String) {
        lock.withLock { _ = handedOff.removeValue(forKey: id) }
        for f in (try? FileManager.default.contentsOfDirectory(at: env.jobs, includingPropertiesForKeys: nil)) ?? [] where Self.cardID(ofJobFile: f) == id {
            try? FileManager.default.removeItem(at: f)
        }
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
        let queue = session.delegateQueue
        session.getAllTasks { tasks in
            let ids = tasks.compactMap(\.taskDescription)
            queue.addOperation { done(ids) }
        }
    }

    // URLSessionDataDelegate
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let id = dataTask.taskDescription else { return }
        painter?.didReceive(data, cardID: id, task: dataTask.taskIdentifier)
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
        painter?.didComplete(cardID: id, task: task.taskIdentifier, isDownload: isDownload, status: http?.statusCode, headers: headers, downloaded: data, error: error)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        painter?.didFinishEvents()
    }
}
