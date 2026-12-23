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

    // MARK: The entries of each source (`ANetDirectory.entries` builds them with these)

    @Test func hubEntryIsConnectedOnlyWhenPairedAndRecentlySeen() {
        let now = t0.addingTimeInterval(1_000)
        let fresh = ComputerMerge.hubEntry(id: "h", name: "Studio", seen: [nil, now.addingTimeInterval(-60)], paired: true, pendingLine: nil, now: now)
        #expect(fresh.connected && fresh.lastSeen == now.addingTimeInterval(-60))
        #expect(fresh.taskTarget == "Studio")                // a hub agent takes a task under its name
        let stale = ComputerMerge.hubEntry(id: "h", name: "Studio", seen: [now.addingTimeInterval(-601)], paired: true, pendingLine: nil, now: now)
        #expect(!stale.connected)
        let unpaired = ComputerMerge.hubEntry(id: "h", name: "Studio", seen: [now], paired: false, pendingLine: nil, now: now)
        #expect(!unpaired.connected && unpaired.taskTarget == nil)
        let pending = ComputerMerge.hubEntry(id: "h", name: "Studio", seen: [], paired: true, pendingLine: "Waiting", now: now)
        #expect(pending.detail == "Waiting" && pending.taskTarget == nil)    // a pairing that is not active takes no task
    }

    @Test func inboxEntryNeedsARecentSuccessfulSync() {
        let now = t0.addingTimeInterval(10_000)
        let ok = ComputerMerge.inboxEntry(aid: "i", name: "Mac", syncedAt: now.addingTimeInterval(-30), lastError: nil, takesTasks: false, now: now)
        #expect(ok.connected && ok.taskTarget == nil)
        let old = ComputerMerge.inboxEntry(aid: "i", name: "Mac", syncedAt: now.addingTimeInterval(-ComputerMerge.freshness), lastError: nil, takesTasks: false, now: now)
        #expect(!old.connected && old.lastSeen != nil)       // reads Last seen, not Connected
        let failing = ComputerMerge.inboxEntry(aid: "i", name: "Mac", syncedAt: now, lastError: "unreachable", takesTasks: true, now: now)
        #expect(!failing.connected && failing.taskTarget == "i")
        let never = ComputerMerge.inboxEntry(aid: "i", name: "Mac", syncedAt: nil, lastError: nil, takesTasks: false, now: now)
        #expect(!never.connected)
    }

    @Test func localOnlyRowHasUnknownReachability() {
        let local = ComputerMerge.localEntry(id: "gw", name: "Mac mini", inboxAID: nil, pairedAt: t0)
        let rows = ComputerMerge.rows([local])
        #expect(rows[0].reachUnknown && !rows[0].connected && rows[0].lastSeen == nil && rows[0].pairedAt == t0)
        #expect(rows[0].taskTarget == nil)
        #expect(!ComputerMerge.noneConnected(rows))          // no "No computer connected" dot for a computer that may be reachable
        let withInbox = ComputerMerge.rows([local, ComputerMerge.inboxEntry(aid: "x", name: "Mac", syncedAt: nil, lastError: nil, takesTasks: false, now: t0)])
        #expect(withInbox.count == 2)                         // the ANet Local entry names no Inbox: two rows
        let merged = ComputerMerge.rows([
            ComputerMerge.localEntry(id: "gw", name: "Mac mini", inboxAID: "x", pairedAt: t0),
            ComputerMerge.inboxEntry(aid: "x", name: "Mac", syncedAt: nil, lastError: nil, takesTasks: false, now: t0),
        ])
        #expect(merged.count == 1 && !merged[0].reachUnknown)    // an Inbox reports reachability for the computer
        #expect(ComputerMerge.noneConnected(merged))
        #expect(ComputerMerge.noneConnected([]))
    }

    @Test func taskTargetPrefersTheHub() {
        let rows = ComputerMerge.rows([
            ComputerMerge.inboxEntry(aid: "x", name: "Mac", syncedAt: nil, lastError: nil, takesTasks: true, now: t0),
            ComputerEntry(source: .hub, agentID: "x", sourceID: "x", name: "Studio", taskTarget: "Studio"),
        ])
        #expect(rows[0].taskTarget == "Studio")
        let inboxOnly = ComputerMerge.rows([ComputerMerge.inboxEntry(aid: "y", name: "Mac", syncedAt: nil, lastError: nil, takesTasks: true, now: t0)])
        #expect(inboxOnly[0].taskTarget == "y")
    }

    @Test func reloadIsThrottled() {
        #expect(ANetDirectory.due(nil, now: t0))
        #expect(!ANetDirectory.due(t0, now: t0.addingTimeInterval(ANetDirectory.reloadInterval - 1)))
        #expect(ANetDirectory.due(t0, now: t0.addingTimeInterval(ANetDirectory.reloadInterval)))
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

/// The state line of a row (`ANetDirectory.stateLine`, main actor: it reads the copy tables).
@MainActor @Suite struct ComputerStateLineTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func eachStateHasItsLine() {
        let now = t0.addingTimeInterval(7_200)
        let local = ComputerMerge.rows([ComputerMerge.localEntry(id: "gw", name: "Mac mini", inboxAID: nil, pairedAt: t0)])[0]
        #expect(ANetDirectory.stateLine(local, now: now) == V4.node("local.settings.paired", PageFormat.dayShort(t0)))
        #expect(ANetDirectory.stateLine(local, now: now) != V4.shell("anet.notResponding"))
        let on = ComputerMerge.rows([ComputerMerge.inboxEntry(aid: "i", name: "Mac", syncedAt: now, lastError: nil, takesTasks: false, now: now)])[0]
        #expect(ANetDirectory.stateLine(on, now: now) == V4.shell("anet.connected"))
        let seen = ComputerMerge.rows([ComputerMerge.inboxEntry(aid: "i", name: "Mac", syncedAt: t0, lastError: nil, takesTasks: false, now: now)])[0]
        #expect(ANetDirectory.stateLine(seen, now: now) == V4.shell("anet.lastSeen", PageFormat.relative(t0, now: now)))
        let pending = ComputerMerge.rows([ComputerMerge.hubEntry(id: "h", name: "S", seen: [], paired: true, pendingLine: "Waiting", now: now)])[0]
        #expect(ANetDirectory.stateLine(pending, now: now) == "Waiting")
        let silent = ComputerMerge.rows([ComputerMerge.hubEntry(id: "h", name: "S", seen: [], paired: true, pendingLine: nil, now: now)])[0]
        #expect(ANetDirectory.stateLine(silent, now: now) == V4.shell("anet.notResponding"))
        for k in ["anet.connected", "anet.notResponding", "anet.computer.gone", "anet.computer.gone.d", "anet.thisPhone.approvals"] {
            #expect(V4.shell(k) != k)                         // every key resolves in the catalog
        }
    }
}
