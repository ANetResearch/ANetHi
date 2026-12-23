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

    init(source: Source, agentID: String?, sourceID: String, name: String, lastSeen: Date? = nil, connected: Bool = false, detail: String? = nil) {
        self.source = source; self.agentID = agentID; self.sourceID = sourceID; self.name = name
        self.lastSeen = lastSeen; self.connected = connected; self.detail = detail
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
            if row.detail == nil { row.detail = e.detail }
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
