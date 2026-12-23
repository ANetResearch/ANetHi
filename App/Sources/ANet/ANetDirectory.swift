import Foundation
import HiCore
import Observation

/// What the ANet tab lists (ia-spec 3.6): the owner's computers, one row per computer from the hub peers, the paired Inboxes and the
/// ANet Local pairing, and the devices of the paired Inboxes. The tab dot reads `anyConnected`. Reloaded when the tab or a computer
/// screen appears and when the root's counts refresh.
@MainActor @Observable
final class ANetDirectory {
    static let shared = ANetDirectory()

    private(set) var computers: [ComputerRow] = []
    private(set) var devices: [InboxDeviceInfo] = []
    private(set) var loaded = false

    /// Any computer answers now (hub peer, Inbox or ANet Local).
    var anyConnected: Bool { computers.contains { $0.connected } }

    func computer(_ id: String) -> ComputerRow? { computers.first { $0.id == id } }

    /// Re-reads the three sources (and, with `devices`, asks each paired Inbox for its device group).
    func reload(_ session: NoteSession, devices withDevices: Bool = false) async {
        let agents = PageAgentsModel()
        await agents.load(session)
        await LocalComputers.shared.reload()
        computers = ComputerMerge.rows(Self.entries(session: session, agents: agents.agents))
        if withDevices { devices = await ANetDevices.load(InboxWiring.center) }
        loaded = true
    }

    /// The entries of the three sources as the app holds them now.
    static func entries(session: NoteSession, agents: [PageAgentsModel.Agent]) -> [ComputerEntry] {
        let now = session.now
        let paired = session.isPaired
        let peers = NodeModel.shared.computers
        var out: [ComputerEntry] = []
        for info in session.hub?.agents ?? [] {
            let peer = peers.first { $0.aid == info.id }
            let seen = [peer?.lastSeenAt, agents.first { $0.name == info.name }?.lastSeen].compactMap { $0 }.max()
            let online = paired && seen.map { now.timeIntervalSince($0) < 600 } == true
            let pending = peer.map { $0.pairing != .active } ?? false
            out.append(ComputerEntry(source: .hub, agentID: info.id, sourceID: info.id, name: info.name, lastSeen: seen, connected: online,
                                     detail: pending ? peer.map { PairingText.line($0.pairing) } : nil))
        }
        for p in InboxWiring.center?.peers ?? [] {
            out.append(ComputerEntry(source: .inbox, agentID: p.aid, sourceID: p.aid, name: p.name, lastSeen: p.syncedAt,
                                     connected: p.lastError == nil && p.syncedAt != nil))
        }
        for r in LocalComputers.shared.rows {
            out.append(ComputerEntry(source: .local, agentID: r.inboxAID, sourceID: r.id, name: r.name))
        }
        return out
    }

    /// The state line of a row: Connected, Last seen {time}, a pairing step, or Not responding.
    static func stateLine(_ r: ComputerRow, now: Date) -> String {
        if r.connected { return V4.shell("anet.connected") }
        if let d = r.detail { return d }
        if let s = r.lastSeen { return V4.shell("anet.lastSeen", PageFormat.relative(s, now: now)) }
        return V4.shell("anet.notResponding")
    }
}
