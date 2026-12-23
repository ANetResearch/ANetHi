import Foundation
import HiCore
import Observation

/// What the ANet tab lists (ia-spec 3.6): the owner's computers, one row per computer from the hub peers, the paired Inboxes and the
/// ANet Local pairing, and the devices of the paired Inboxes. The tab dot reads `noneConnected`.
///
/// Cost: `refresh` only re-reads what the app holds in memory, so the root calls it on every count refresh. `reload` also reads the
/// vault (the agents' last tasks) and the ANet Local pairing (Keychain) at most once per `reloadInterval`, and asks each paired
/// Inbox for its device group at most once per `reloadInterval`; the ANet tab calls it only while it is selected, and a pull to
/// refresh or a removal forces it.
@MainActor @Observable
final class ANetDirectory {
    static let shared = ANetDirectory()
    /// The least time between two reads of the vault, the Keychain or the Inboxes' device groups.
    nonisolated static let reloadInterval: TimeInterval = 60

    private(set) var computers: [ComputerRow] = []
    private(set) var devices: [InboxDeviceInfo] = []
    private(set) var loaded = false
    @ObservationIgnored private var agents: [PageAgentsModel.Agent] = []
    @ObservationIgnored private var sourcesAt: Date?
    @ObservationIgnored private var devicesAt: Date?

    /// The tab's *No computer connected* dot (`ComputerMerge.noneConnected`).
    var noneConnected: Bool { ComputerMerge.noneConnected(computers) }

    func computer(_ id: String) -> ComputerRow? { computers.first { $0.id == id } }

    /// Re-reads the three sources (and, with `devices`, asks each paired Inbox for its device group), each at most once per
    /// `reloadInterval` unless `force`.
    func reload(_ session: NoteSession, devices withDevices: Bool = false, force: Bool = false) async {
        if force || Self.due(sourcesAt, now: Date()) {
            sourcesAt = Date()
            let model = PageAgentsModel()
            await model.load(session)
            agents = model.agents
            await LocalComputers.shared.reload()
        }
        refresh(session)
        loaded = true
        if withDevices, force || Self.due(devicesAt, now: Date()) {
            devicesAt = Date()
            devices = await ANetDevices.load(InboxWiring.center)
        }
    }

    /// Rebuilds the rows from what the app holds in memory: no vault, Keychain or network.
    func refresh(_ session: NoteSession) {
        computers = ComputerMerge.rows(Self.entries(session: session, agents: agents))
    }

    nonisolated static func due(_ last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= reloadInterval
    }

    /// Whether a paired Inbox takes new tasks from the phone (contract 1.3 `start`). False until lane ia-h2's `TaskLink.canStart(_:)`
    /// is merged; the integration returns `TaskLink.canStart(aid)` here.
    static func inboxTakesTasks(_ aid: String) -> Bool { false }

    /// The entries of the three sources as the app holds them now.
    static func entries(session: NoteSession, agents: [PageAgentsModel.Agent]) -> [ComputerEntry] {
        let now = session.now
        let paired = session.isPaired
        let peers = NodeModel.shared.computers
        var out: [ComputerEntry] = []
        for info in session.hub?.agents ?? [] {
            let peer = peers.first { $0.aid == info.id }
            let pending: String? = peer.flatMap { $0.pairing != .active ? PairingText.line($0.pairing) : nil }
            out.append(ComputerMerge.hubEntry(id: info.id, name: info.name, seen: [peer?.lastSeenAt, agents.first { $0.name == info.name }?.lastSeen],
                                              paired: paired, pendingLine: pending, now: now))
        }
        for p in InboxWiring.center?.peers ?? [] {
            out.append(ComputerMerge.inboxEntry(aid: p.aid, name: p.name, syncedAt: p.syncedAt, lastError: p.lastError,
                                                takesTasks: inboxTakesTasks(p.aid), now: now))
        }
        for r in LocalComputers.shared.rows {
            out.append(ComputerMerge.localEntry(id: r.id, name: r.name, inboxAID: r.inboxAID, pairedAt: r.pairedAt))
        }
        return out
    }

    /// The state line of a row: Connected, a pairing step, Paired {day} (ANet Local only), Last seen {time}, or Not responding.
    static func stateLine(_ r: ComputerRow, now: Date) -> String {
        if r.connected { return V4.shell("anet.connected") }
        if let d = r.detail { return d }
        if r.reachUnknown { return V4.node("local.settings.paired", PageFormat.dayShort(r.pairedAt ?? now)) }
        if let s = r.lastSeen { return V4.shell("anet.lastSeen", PageFormat.relative(s, now: now)) }
        return V4.shell("anet.notResponding")
    }
}
