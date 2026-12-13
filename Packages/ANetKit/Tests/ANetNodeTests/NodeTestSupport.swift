import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire

let testHubURL = URL(string: "http://127.0.0.1:18088")!

func tempDir(_ name: String = "node") -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("anetnode-\(name)-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

final class SinkBox: InboundSink, @unchecked Sendable {
    private let lock = NSLock()
    private var _items: [InboundItem] = []
    private var _fail = 0
    var items: [InboundItem] { lock.lock(); defer { lock.unlock() }; return _items }
    func failNext(_ n: Int) { lock.lock(); _fail = n; lock.unlock() }
    struct Refused: Error {}
    func accept(_ item: InboundItem) async throws {
        let refuse: Bool = lock.withLock {
            if _fail > 0 { _fail -= 1; return true }
            if !_items.contains(where: { $0.ix == item.ix }) { _items.append(item) }
            return false
        }
        if refuse { throw Refused() }
    }
}

final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [NodeEvent] = []
    var events: [NodeEvent] { lock.lock(); defer { lock.unlock() }; return _events }
    init(_ stream: AsyncStream<NodeEvent>) {
        Task { [weak self] in for await e in stream { self?.append(e) } }
    }
    private func append(_ e: NodeEvent) { lock.lock(); _events.append(e); lock.unlock() }
    func wait(timeout: TimeInterval = 5, _ pred: (NodeEvent) -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if events.contains(where: pred) { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return events.contains(where: pred)
    }
}

struct Phone {
    let node: ANetNode
    let log: EventLog
    let sink = SinkBox()
    let keystore: Keystore
    let dir: URL
    var aid: String { get async { (try? await node.ownCard().aid) ?? "" } }
}

func makePhone(_ hub: FakeHub, name: String = "phone", clock: NodeClock = SystemNodeClock(), keystore: Keystore = MemoryKeystore(), dir: URL? = nil,
               random: RandomSource = SystemRandom(), join: Bool = true) async throws -> Phone {
    let d = dir ?? tempDir(name)
    // no federation key: these phones hold no roster and ask no hub directory (StandbyTests passes its test key)
    let node = try await ANetNode(config: NodeConfig(directory: d, keystore: keystore, transport: hub, clock: clock, random: random, deviceName: name,
                                                     federationKeys: []))
    try await node.configureHub(testHubURL, expectedHubAID: nil)
    let p = Phone(node: node, log: EventLog(node.events), keystore: keystore, dir: d)
    await node.setSink(p.sink)
    if join {
        _ = try await node.ownCard()
        let rep = await node.drain(reason: .foreground, deadline: Date().addingTimeInterval(60))
        #expect(rep.errors.isEmpty, "join errors: \(rep.errors)")
    }
    return p
}

func drain(_ n: ANetNode, _ reason: NodeDrainReason = .foreground) async -> DrainSummary {
    await n.drain(reason: reason, deadline: Date().addingTimeInterval(60))
}
