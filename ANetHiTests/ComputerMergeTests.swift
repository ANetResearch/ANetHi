import Foundation
import Testing
import HiCore
@testable import ANetHi

// Lane ia-h1 (ia-spec 3.6): the Computers section merges the hub peers, the paired Inboxes and the computers paired through ANet
// Local into one row per computer; the Devices section lists the cards and phones of the Inbox device groups.

@Suite struct ComputerMergeTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func sameAgentIDGivesOneRow() {
        let rows = ComputerMerge.rows([
            ComputerEntry(source: .hub, agentID: "aid1", sourceID: "hubpeer1", name: "Studio"),
            ComputerEntry(source: .inbox, agentID: "aid1", sourceID: "inbox1", name: "studio-inbox"),
            ComputerEntry(source: .local, agentID: "aid1", sourceID: "gw1", name: "Studio Mac"),
        ])
        #expect(rows.count == 1)
        #expect(rows[0].id == "aid1")
        #expect(rows[0].hubAID == "hubpeer1" && rows[0].hubName == "Studio")
        #expect(rows[0].inboxAID == "inbox1" && rows[0].localID == "gw1")
        #expect(rows[0].sources == [.hub, .inbox, .local])
    }

    @Test func entryWithoutAgentIDStaysARowOfItsOwn() {
        let rows = ComputerMerge.rows([
            ComputerEntry(source: .hub, agentID: nil, sourceID: "Research", name: "Research"),
            ComputerEntry(source: .inbox, agentID: "", sourceID: "inbox2", name: "Research"),
        ])
        #expect(rows.count == 2)
        #expect(Set(rows.map(\.id)) == ["hub:Research", "inbox:inbox2"])
    }

    @Test func nameComesFromHubThenInboxThenLocal() {
        let a = ComputerMerge.rows([
            ComputerEntry(source: .local, agentID: "x", sourceID: "gw", name: "Local name"),
            ComputerEntry(source: .inbox, agentID: "x", sourceID: "in", name: "Inbox name"),
        ])
        #expect(a[0].name == "Inbox name")
        let b = ComputerMerge.rows([
            ComputerEntry(source: .local, agentID: "x", sourceID: "gw", name: "Local name"),
            ComputerEntry(source: .hub, agentID: "x", sourceID: "hp", name: ""),
        ])
        #expect(b[0].name == "Local name")                    // an empty name is skipped
    }

    @Test func connectedWhenAnySourceIsAndLatestContactKept() {
        let rows = ComputerMerge.rows([
            ComputerEntry(source: .hub, agentID: "x", sourceID: "hp", name: "A", lastSeen: t0, connected: false, detail: "Waiting"),
            ComputerEntry(source: .inbox, agentID: "x", sourceID: "in", name: "A", lastSeen: t0.addingTimeInterval(60), connected: true),
        ])
        #expect(rows[0].connected)
        #expect(rows[0].lastSeen == t0.addingTimeInterval(60))
        #expect(rows[0].detail == nil)                        // a connected computer shows Connected, not a pairing line
        let off = ComputerMerge.rows([ComputerEntry(source: .hub, agentID: "y", sourceID: "hp", name: "B", detail: "Waiting")])
        #expect(!off[0].connected && off[0].detail == "Waiting")
    }

    @Test func connectedFirstThenByName() {
        let rows = ComputerMerge.rows([
            ComputerEntry(source: .hub, agentID: "1", sourceID: "1", name: "beta"),
            ComputerEntry(source: .hub, agentID: "2", sourceID: "2", name: "Alpha"),
            ComputerEntry(source: .hub, agentID: "3", sourceID: "3", name: "Zulu", connected: true),
        ])
        #expect(rows.map(\.name) == ["Zulu", "Alpha", "beta"])
    }

    @Test func devicesListCardsAndPhonesOnce() {
        let all = [
            InboxDeviceInfo(aid: "c1", kind: InboxDeviceInfo.card, name: "Card", inbox: "i1"),
            InboxDeviceInfo(aid: "c1", kind: InboxDeviceInfo.card, name: "Card", inbox: "i2"),      // in two groups: listed once
            InboxDeviceInfo(aid: "p1", kind: InboxDeviceInfo.phone, name: "This phone", inbox: "i1", isThisPhone: true),
            InboxDeviceInfo(aid: "p2", kind: InboxDeviceInfo.phone, name: "Other phone", inbox: "i1"),
            InboxDeviceInfo(aid: "d1", kind: InboxDeviceInfo.desktop, name: "Desk", inbox: "i1"),
        ]
        #expect(ANetDevices.listed(all).map(\.aid) == ["c1", "p2"])
    }
}
