import Foundation
@testable import ANetNode
@testable import ANetWire

// Interop harness (spec 7.5). Skipped unless ANET_RIG_HUB_URL is set. `scripts/interop.sh` runs one phase per `swift test` process on the
// Mac; a "phone restart" is a new process on the same state directory ($ANETHI_INTEROP_STATE/<phone>). Output lines the driver reads:
//   INTEROP-DATA key=value        values the driver needs (AIDs, interaction ids, counts)
//   INTEROP <phase> PASS|FAIL ... verdict of the phase
// The only host any request may reach is the one in ANET_RIG_HUB_URL (the transport refuses every other host).

enum Env {
    static func get(_ k: String) -> String? { ProcessInfo.processInfo.environment[k].flatMap { (v: String) -> String? in v.isEmpty ? nil : v } }
    static var hubURL: URL? { if let v = get("ANET_RIG_HUB_URL") { return URL(string: v) }; return nil }
    static var phase: String? { return get("ANET_PHASE") }
    static var phoneName: String { return get("ANET_PHONE") ?? "phone1" }
    static var stateRoot: URL { return URL(fileURLWithPath: get("ANETHI_INTEROP_STATE") ?? "/tmp/anethi-interop") }
}

func out(_ k: String, _ v: String) { print("INTEROP-DATA \(k)=\(v)"); fflush(stdout) }
func say(_ s: String) { print("INTEROP-NOTE \(s)"); fflush(stdout) }

/// A transport that records every request path, so a test can prove that nothing was sent (I11).
final class RecordingTransport: HubTransport, @unchecked Sendable {
    let inner: HubTransport
    private let lock = NSLock()
    private var _paths: [String] = []
    private var _homes: [String] = []
    var paths: [String] { lock.withLock { _paths } }
    /// The `X-ANet-Home` of each `/relay/send` ("" for none).
    var homes: [String] { lock.withLock { _homes } }
    init(_ inner: HubTransport) { self.inner = inner }
    func send(_ request: HubRequest, base: URL) async throws -> HubResponse {
        lock.withLock {
            _paths.append(request.method + " " + request.path)
            if request.path == "/relay/send" { _homes.append(request.headers["X-ANet-Home"] ?? "") }
        }
        return try await inner.send(request, base: base)
    }
}

/// The kernel stand-in: persists the set of accepted interaction ids (the harness's idempotent `h_run` commit) and every offer.
final class FileSink: InboundSink, @unchecked Sendable {
    let dir: URL
    private let lock = NSLock()
    init(dir: URL) { self.dir = dir }
    var accepted: [String] { read("accepted.txt") }
    var offers: [String] { read("offers.txt") }
    private func read(_ n: String) -> [String] { ((try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    private func append(_ n: String, _ s: String) {
        let u = dir.appendingPathComponent(n)
        if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(Data((s + "\n").utf8)); try? h.close() }
        else { try? (s + "\n").write(to: u, atomically: true, encoding: .utf8) }
    }
    func accept(_ item: InboundItem) async throws {
        lock.withLock {
            append("offers.txt", item.ix)
            if !read("accepted.txt").contains(item.ix) { append("accepted.txt", item.ix); append("texts.txt", item.ix + "\t" + item.text) }
        }
    }
    var texts: [String: String] {
        var m: [String: String] = [:]
        for l in read("texts.txt") { let p = l.split(separator: "\t", maxSplits: 1).map(String.init); if p.count == 2 { m[p[0]] = p[1] } }
        return m
    }
}

final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var _all: [NodeEvent] = []
    var all: [NodeEvent] { lock.withLock { _all } }
    init(_ s: AsyncStream<NodeEvent>) { Task { [weak self] in for await e in s { self?.add(e) } } }
    private func add(_ e: NodeEvent) { lock.withLock { _all.append(e) } }
    func has(_ p: (NodeEvent) -> Bool) -> Bool { all.contains(where: p) }
}

struct InteropPhone {
    let node: ANetNode
    let sink: FileSink
    let events: Events
    let dir: URL
    let transport: RecordingTransport
    let clock: OffsetClock
    var store: NodeStore { node.store }

    static func open(name: String = Env.phoneName, clockOffsetMS: Int64? = nil, dropDB: Bool = false, dropKeys: Bool = false) async throws -> InteropPhone {
        guard let url = Env.hubURL else { throw NodeError.notConfigured }
        let dir = Env.stateRoot.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let nodeDir = dir.appendingPathComponent("node"), keyDir = dir.appendingPathComponent("keys")
        if dropDB { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: nodeDir.appendingPathComponent("node.sqlite" + s)) } }
        if dropKeys { try? FileManager.default.removeItem(at: keyDir) }
        let ks = try FileKeystore(directory: keyDir)
        let clock = OffsetClock(offsetMS: clockOffsetMS ?? Int64(Env.get("ANET_CLOCK_OFFSET_MS") ?? "0") ?? 0)
        let t = RecordingTransport(URLSessionHubTransport(allowedHosts: [url.host ?? "127.0.0.1"]))
        // a local rig hub outside any roster: no federation key, no hub directory
        let node = try await ANetNode(config: NodeConfig(directory: nodeDir, keystore: ks, transport: t, clock: clock, deviceName: name, federationKeys: []))
        let sink = FileSink(dir: dir)
        await node.setSink(sink)
        return InteropPhone(node: node, sink: sink, events: Events(node.events), dir: dir, transport: t, clock: clock)
    }

    func configure() async throws { try await node.configureHub(Env.hubURL!, expectedHubAID: Env.get("ANET_HUB_AID")) }
    func drain(_ r: NodeDrainReason = .foreground, seconds: TimeInterval = 40) async -> DrainSummary { await node.drain(reason: r, deadline: Date().addingTimeInterval(seconds)) }

    /// Drain every 2 s until `cond` holds or `timeout` seconds pass.
    @discardableResult
    func pump(_ timeout: TimeInterval, until cond: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            _ = await drain()
            if await cond() { return true }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        return await cond()
    }

    func ixOf(taskID: String) -> String? { store.interaction(taskID: taskID)?.ix }
}

struct PhaseFailure: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }
func check(_ cond: @autoclosure () -> Bool, _ msg: @autoclosure () -> String) throws { if !cond() { throw PhaseFailure(msg()) } }
