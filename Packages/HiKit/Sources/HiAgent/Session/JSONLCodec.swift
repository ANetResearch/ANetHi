import Foundation
import HiAgentCore

/// pi-compatible JSONL export/import with the v1 -> v2 -> v3 migrations (session-manager.ts:286-350).
public enum JSONLCodec {
    public static func export(_ store: SessionStore, _ s: SessionHandle) throws -> Data {
        let header = try store.database.db.scalar("SELECT header FROM h_session WHERE id=?", [.text(s.id)])?.text ?? "{}"
        var lines = [header]
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for e in try store.entries(of: s) { lines.append(String(decoding: try enc.encode(e), as: UTF8.self)) }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    /// Parses lines (malformed lines are skipped, as pi does) and migrates to version 3. Returns header and entries as JSON.
    public static func parse(_ data: Data) -> (header: JSONObject, entries: [JSONObject]) {
        var header: JSONObject = [:]
        var entries: [JSONObject] = []
        var fileOrder: [Int?] = []          // position in `entries` for each parsed line (nil = the header); pi indexes the whole file
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard let v = JSONValue.parse(String(line)), case .object(let o) = v else { continue }
            if o["type"]?.stringValue == "session" { header = o; fileOrder.append(nil) } else { fileOrder.append(entries.count); entries.append(o) }
        }
        let version = header["version"]?.intValue ?? 1
        if version < 2 {
            var prev: String?
            var ids = Set<String>()
            var idList: [String] = []
            for i in entries.indices {
                var id = String(UUID().uuidString.lowercased().prefix(8))
                while ids.contains(id) { id = UUID().uuidString.lowercased() }
                ids.insert(id); idList.append(id)
                entries[i]["id"] = .string(id); entries[i]["parentId"] = prev.map { .string($0) } ?? .null
                prev = id
            }
            for i in entries.indices where entries[i]["type"]?.stringValue == "compaction" {
                if let idx = entries[i]["firstKeptEntryIndex"]?.intValue, idx >= 0, idx < fileOrder.count, let pos = fileOrder[idx] { entries[i]["firstKeptEntryId"] = .string(idList[pos]) }
                entries[i]["firstKeptEntryIndex"] = nil
            }
        }
        if version < 3 {
            for i in entries.indices where entries[i]["type"]?.stringValue == "message" {
                if case .object(var m)? = entries[i]["message"], m["role"]?.stringValue == "hookMessage" { m["role"] = "custom"; entries[i]["message"] = .object(m) }
            }
        }
        header["version"] = 3
        return (header, entries)
    }

    /// Creates a session with the given id from a pi session file. Entry ids are kept; the leaf is the last entry.
    @discardableResult
    public static func importSession(_ data: Data, into store: SessionStore, as id: String? = nil) throws -> SessionHandle {
        let (header, objs) = parse(data)
        let sid = id ?? header["id"]?.stringValue ?? UUID().uuidString.lowercased()
        let handle = try store.createSession(id: sid)
        let db = store.database.db
        try db.transaction {
            var last: String?
            for o in objs {
                let entry = try JSONDecoder().decode(SessionEntry.self, from: Data(JSONValue.object(o).canonicalString.utf8))
                let body = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
                let seq = (try db.scalar("SELECT COALESCE(MAX(seq), 0) + 1 FROM h_entry WHERE session_id=?", [.text(sid)])?.int) ?? 1
                try db.run("INSERT INTO h_entry(session_id, seq, id, parent_id, type, ts, body) VALUES(?,?,?,?,?,?,?)",
                           [.text(sid), .int(seq), .text(entry.id), .opt(entry.parentId), .text(entry.kind.typeName), .double(entry.timestamp.timeIntervalSince1970), .text(body)])
                last = entry.id
            }
            try db.run("UPDATE h_session SET leaf_id=?, header=? WHERE id=?", [.opt(last), .text(JSONValue.object(header).canonicalString), .text(sid)])
        }
        return handle
    }
}
