import Foundation
import CryptoKit
import Testing
@testable import ANetNode
@testable import ANetWire

/// The production federation key compiled into this build (connectivity v2 3.4.2), and, when `ANET_LIVE_HUBS=1`, the roster and
/// hub records the live roster hubs serve, taken through the node's own directory refresh (`GET /v4/hubs`, wire 4).
@Suite struct FederationKeyTests {
    static let liveSeeds = [URL(string: "https://hub.agentnetwork.org.cn")!, URL(string: "https://hub2.agentnetwork.org.cn")!]

    @Test func theCompiledKeyIsTheProductionFederationKey() {
        #expect(ANetNode.compiledFederationKeys.count == 1)
        let k = ANetNode.compiledFederationKeys[0]
        #expect(B64URL.encode(k) == "chiKW_AgFJeL3FJeaChmuP2CBCqLQis__9_PGrOAEqU")
        #expect(Data(SHA256.hash(data: k)).map { String(format: "%02x", $0) }.joined() == "17785c3decb8734ac0f5faf5732c4d4882ebeb5f4effbef9a9857926c7e0f354")
        #expect(ANetNode.compiledFederationEpoch == 1)
        #expect(NodeConfig(directory: tempDir("fedkey"), keystore: MemoryKeystore()).federationKeys == ANetNode.compiledFederationKeys)
    }

    @Test func theLiveHubsServeARosterThisBuildAccepts() async throws {
        guard ProcessInfo.processInfo.environment["ANET_LIVE_HUBS"] == "1" else { return }
        let node = try await ANetNode(config: NodeConfig(directory: tempDir("live-hubs"), keystore: MemoryKeystore(), rosterSeeds: Self.liveSeeds))
        await node.refreshHubDirectory(deadline: Date().addingTimeInterval(60))
        let st = node.store
        let roster = try #require(await node.heldRoster(), "no roster held: refused \(st.counter("roster-refused")), void \(st.counter("roster-key-transition-missed"))")
        #expect(roster.seq >= 1 && roster.hubs.count >= 2)
        #expect(st.kvInt("roster_sources") == 2 && st.kvInt("fed_epoch") == 1)
        for h in roster.hubs {
            let rec = try #require(await node.heldRecord(h.aid), "no verified record for \(h.api)")
            print("LIVE-HUBS roster seq \(roster.seq) hub \(h.api) region \(h.region) record seq \(rec.seq) push \(rec.push) standby \(rec.standby)")
        }
        // a hub may serve an older gossip copy of another hub's record: refused once a newer one is held (record-refused), harmless
        print("LIVE-HUBS older records refused: \(st.counter("record-refused"))")
        #expect(st.counter("record-equivocation") == 0 && st.counter("record-kel-fork") == 0 && st.counter("roster-refused") == 0)
    }
}
