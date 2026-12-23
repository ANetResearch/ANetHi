import Foundation

/// One computer as one source knows it (ia-spec 3.6): a hub peer, a paired Inbox or a computer paired through ANet Local.
nonisolated struct ComputerEntry: Hashable, Sendable {
    nonisolated enum Source: String, Hashable, Sendable, CaseIterable { case hub, inbox, local }

    var source: Source
    /// The agent id that identifies the computer across sources; nil keeps the entry a row of its own.
    var agentID: String?
    /// The id within its source: the hub peer's AID, the Inbox's AID, the ANet Local gateway id.
    var sourceID: String
    var name: String
    var lastSeen: Date?
    /// The computer answers now.
    var connected: Bool
    /// A line that replaces the state line (a pairing that is not finished, for example).
    var detail: String?
    /// When the phone paired with the computer (ANet Local: the only date that source has).
    var pairedAt: Date?
    /// What *New task on {name}* names when this source takes a task from the phone: the hub agent's name, or the Inbox AID. Nil
    /// when it does not (a pairing that is not finished, an Inbox that does not declare new tasks, ANet Local).
    var taskTarget: String?

    init(source: Source, agentID: String?, sourceID: String, name: String, lastSeen: Date? = nil, connected: Bool = false, detail: String? = nil,
         pairedAt: Date? = nil, taskTarget: String? = nil) {
        self.source = source; self.agentID = agentID; self.sourceID = sourceID; self.name = name
        self.lastSeen = lastSeen; self.connected = connected; self.detail = detail
        self.pairedAt = pairedAt; self.taskTarget = taskTarget
    }
}

/// One row of the Computers section: every entry of one computer.
nonisolated struct ComputerRow: Identifiable, Hashable, Sendable {
    /// The agent id, or `<source>:<sourceID>` for an entry without one. Also the id of `Route.computer`.
    var id: String
    var name: String
    var lastSeen: Date?
    var connected: Bool
    var detail: String?
    /// The hub peer: its AID and the name its tasks and approval level are kept under.
    var hubAID: String?
    var hubName: String?
    var inboxAID: String?
    var localID: String?
    var pairedAt: Date?
    /// The target of *New task on {name}* (`Route.newTask(computer:)`): the hub agent's name first, else the Inbox AID. Nil when no
    /// source of the row takes a task from the phone; the button is then not offered (ia-spec 0.2).
    var taskTarget: String?

    /// Only ANet Local knows this computer, and that source reports no reachability: the row reads its pairing date, never
    /// "Not responding", and does not count toward the tab's *No computer connected* dot.
    var reachUnknown: Bool { hubAID == nil && inboxAID == nil && localID != nil }

    var sources: [ComputerEntry.Source] {
        var s: [ComputerEntry.Source] = []
        if hubAID != nil { s.append(.hub) }
        if inboxAID != nil { s.append(.inbox) }
        if localID != nil { s.append(.local) }
        return s
    }
}

/// Merges the three sources into one row per computer (ia-spec 3.6). Pure; tested in `ComputerMergeTests`.
nonisolated enum ComputerMerge {
    /// A hub peer or an Inbox counts as connected when the phone heard from it within this window.
    static let freshness: TimeInterval = 600

    /// The hub peer of a hub agent. `seen`: the peer's and the agent's last contact; `pendingLine`: the pairing step while the pairing
    /// is not active. It takes tasks while the phone is paired and the pairing is active.
    static func hubEntry(id: String, name: String, seen: [Date?], paired: Bool, pendingLine: String?, now: Date) -> ComputerEntry {
        let last = seen.compactMap { $0 }.max()
        let online = paired && last.map { now.timeIntervalSince($0) < freshness } == true
        return ComputerEntry(source: .hub, agentID: id, sourceID: id, name: name, lastSeen: last, connected: online, detail: pendingLine,
                             taskTarget: paired && pendingLine == nil ? name : nil)
    }

    /// A paired Inbox: connected while its last sync succeeded within `freshness`. `takesTasks`: it declares new tasks from the phone.
    static func inboxEntry(aid: String, name: String, syncedAt: Date?, lastError: String?, takesTasks: Bool, now: Date) -> ComputerEntry {
        let fresh = lastError == nil && syncedAt.map { now.timeIntervalSince($0) < freshness } == true
        return ComputerEntry(source: .inbox, agentID: aid, sourceID: aid, name: name, lastSeen: syncedAt, connected: fresh,
                             taskTarget: takesTasks ? aid : nil)
    }

    /// A computer paired through ANet Local: never connected or seen (no reachability signal), only its pairing date.
    static func localEntry(id: String, name: String, inboxAID: String?, pairedAt: Date) -> ComputerEntry {
        ComputerEntry(source: .local, agentID: inboxAID, sourceID: id, name: name, pairedAt: pairedAt)
    }

    /// The tab's *No computer connected* dot: no row is connected, and none is a row whose reachability is unknown.
    static func noneConnected(_ rows: [ComputerRow]) -> Bool {
        !rows.contains { $0.connected || $0.reachUnknown }
    }

    /// Entries with the same agent id give one row; an entry without one stays a row of its own. The name comes from the hub, then
    /// the Inbox, then ANet Local; the row is connected when any source is; the last contact is the latest one. Connected rows come
    /// first, then by name.
    static func rows(_ entries: [ComputerEntry]) -> [ComputerRow] {
        var order: [String] = []
        var byID: [String: ComputerRow] = [:]
        for e in entries {
            let key = rowID(e)
            var row = byID[key] ?? ComputerRow(id: key, name: "", lastSeen: nil, connected: false)
            if byID[key] == nil { order.append(key) }
            switch e.source {
            case .hub: row.hubAID = e.sourceID; row.hubName = e.name
            case .inbox: row.inboxAID = e.sourceID
            case .local: row.localID = e.sourceID
            }
            row.connected = row.connected || e.connected
            if let s = e.lastSeen { row.lastSeen = max(row.lastSeen ?? s, s) }
            if let p = e.pairedAt { row.pairedAt = min(row.pairedAt ?? p, p) }
            if row.detail == nil { row.detail = e.detail }
            if row.taskTarget == nil || e.source == .hub, let t = e.taskTarget { row.taskTarget = t }      // the hub first
            byID[key] = row
        }
        var rows: [ComputerRow] = []
        for key in order {
            guard var row = byID[key] else { continue }
            row.name = name(of: key, in: entries)
            if row.connected { row.detail = nil }
            rows.append(row)
        }
        return rows.sorted { a, b in
            if a.connected != b.connected { return a.connected }
            let c = a.name.localizedCaseInsensitiveCompare(b.name)
            return c == .orderedSame ? a.id < b.id : c == .orderedAscending
        }
    }

    static func rowID(_ e: ComputerEntry) -> String {
        if let a = e.agentID, !a.isEmpty { return a }
        return e.source.rawValue + ":" + e.sourceID
    }

    private static func name(of key: String, in entries: [ComputerEntry]) -> String {
        let mine = entries.filter { rowID($0) == key && !$0.name.isEmpty }
        for s in ComputerEntry.Source.allCases {
            if let e = mine.first(where: { $0.source == s }) { return e.name }
        }
        return key
    }
}
