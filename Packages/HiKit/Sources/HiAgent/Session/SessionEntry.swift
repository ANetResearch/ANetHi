import Foundation
import HiAgentCore

/// Session entry model (pi session-manager.ts:41-197, version 3). Stored as the pi JSON shape in `h_entry.body`.
public struct UsageEntry: Sendable, Hashable, Codable {
    public var kind: String; public var provider: String; public var model: String; public var usage: Usage; public var note: String?
    public init(kind: String, provider: String, model: String, usage: Usage, note: String? = nil) {
        self.kind = kind; self.provider = provider; self.model = model; self.usage = usage; self.note = note
    }
}

public struct CompactionEntry: Sendable, Hashable, Codable {
    public var summary: String
    public var firstKeptEntryId: String
    public var tokensBefore: Int
    public var details: JSONValue?
    public var usage: Usage?
    public var fromHook: Bool?
    /// Complete prompt and tool state at this boundary (older system messages are dropped from the kept range).
    public var systemMessage: SystemMessage?
    public init(summary: String, firstKeptEntryId: String, tokensBefore: Int, details: JSONValue? = nil, usage: Usage? = nil, fromHook: Bool? = nil, systemMessage: SystemMessage? = nil) {
        self.summary = summary; self.firstKeptEntryId = firstKeptEntryId; self.tokensBefore = tokensBefore; self.details = details
        self.usage = usage; self.fromHook = fromHook; self.systemMessage = systemMessage
    }
}

public struct BranchSummaryEntry: Sendable, Hashable, Codable {
    public var fromId: String; public var summary: String; public var details: JSONValue?; public var usage: Usage?; public var fromHook: Bool?
    public init(fromId: String, summary: String, details: JSONValue? = nil, usage: Usage? = nil, fromHook: Bool? = nil) {
        self.fromId = fromId; self.summary = summary; self.details = details; self.usage = usage; self.fromHook = fromHook
    }
}

public struct SessionEntry: Sendable, Hashable, Codable {
    public enum Kind: Sendable, Hashable {
        case message(AgentMessage)
        case thinkingLevelChange(ThinkingLevel)
        case modelChange(provider: String, modelId: String)
        case usage(UsageEntry)
        case compaction(CompactionEntry)
        case branchSummary(BranchSummaryEntry)
        case custom(customType: String, data: JSONValue?)
        case customMessage(CustomMessage)
        case contextEdit(targetId: String, replacement: JSONValue?)
        case label(targetId: String, label: String?)
        case sessionInfo(name: String?)

        public var typeName: String {
            switch self {
            case .message: "message"; case .thinkingLevelChange: "thinking_level_change"; case .modelChange: "model_change"; case .usage: "usage"
            case .compaction: "compaction"; case .branchSummary: "branch_summary"; case .custom: "custom"; case .customMessage: "custom_message"
            case .contextEdit: "context_edit"; case .label: "label"; case .sessionInfo: "session_info"
            }
        }
    }

    public var id: String
    public var parentId: String?
    public var timestamp: Date
    public var kind: Kind
    public init(id: String, parentId: String?, timestamp: Date, kind: Kind) { self.id = id; self.parentId = parentId; self.timestamp = timestamp; self.kind = kind }

    enum K: String, CodingKey {
        case type, id, parentId, timestamp, message, thinkingLevel, provider, modelId, kind, model, usage, note
        case summary, firstKeptEntryId, tokensBefore, details, fromHook, systemMessage, fromId
        case customType, data, content, display, targetId, label, name, replacement
    }

    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        parentId = try c.decodeIfPresent(String.self, forKey: .parentId)
        timestamp = ISO.parse(try c.decodeIfPresent(String.self, forKey: .timestamp) ?? "") ?? Date(timeIntervalSince1970: 0)
        switch try c.decode(String.self, forKey: .type) {
        case "message": kind = .message(try c.decode(AgentMessage.self, forKey: .message))
        case "thinking_level_change": kind = .thinkingLevelChange(ThinkingLevel(rawValue: try c.decode(String.self, forKey: .thinkingLevel)) ?? .off)
        case "model_change": kind = .modelChange(provider: try c.decode(String.self, forKey: .provider), modelId: try c.decode(String.self, forKey: .modelId))
        case "usage":
            kind = .usage(UsageEntry(kind: try c.decode(String.self, forKey: .kind), provider: try c.decode(String.self, forKey: .provider),
                                     model: try c.decode(String.self, forKey: .model), usage: try c.decode(Usage.self, forKey: .usage),
                                     note: try c.decodeIfPresent(String.self, forKey: .note)))
        case "compaction":
            kind = .compaction(CompactionEntry(summary: try c.decode(String.self, forKey: .summary), firstKeptEntryId: try c.decode(String.self, forKey: .firstKeptEntryId),
                                               tokensBefore: try c.decodeIfPresent(Int.self, forKey: .tokensBefore) ?? 0, details: try c.decodeIfPresent(JSONValue.self, forKey: .details),
                                               usage: try c.decodeIfPresent(Usage.self, forKey: .usage), fromHook: try c.decodeIfPresent(Bool.self, forKey: .fromHook),
                                               systemMessage: try c.decodeIfPresent(SystemMessage.self, forKey: .systemMessage)))
        case "branch_summary":
            kind = .branchSummary(BranchSummaryEntry(fromId: try c.decode(String.self, forKey: .fromId), summary: try c.decode(String.self, forKey: .summary),
                                                     details: try c.decodeIfPresent(JSONValue.self, forKey: .details), usage: try c.decodeIfPresent(Usage.self, forKey: .usage),
                                                     fromHook: try c.decodeIfPresent(Bool.self, forKey: .fromHook)))
        case "custom": kind = .custom(customType: try c.decode(String.self, forKey: .customType), data: try c.decodeIfPresent(JSONValue.self, forKey: .data))
        case "custom_message":
            let content: [UserContent]
            if let s = try? c.decode(String.self, forKey: .content) { content = [.text(s)] } else { content = try c.decodeIfPresent([UserContent].self, forKey: .content) ?? [] }
            kind = .customMessage(CustomMessage(customType: try c.decode(String.self, forKey: .customType), content: content,
                                                details: try c.decodeIfPresent(JSONValue.self, forKey: .details),
                                                display: try c.decodeIfPresent(Bool.self, forKey: .display) ?? true, timestamp: timestamp))
        case "context_edit": kind = .contextEdit(targetId: try c.decode(String.self, forKey: .targetId), replacement: try c.decodeIfPresent(JSONValue.self, forKey: .replacement))
        case "label": kind = .label(targetId: try c.decode(String.self, forKey: .targetId), label: try c.decodeIfPresent(String.self, forKey: .label))
        case "session_info": kind = .sessionInfo(name: try c.decodeIfPresent(String.self, forKey: .name))
        default: kind = .custom(customType: "unknown", data: nil)
        }
    }

    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: K.self)
        try c.encode(kind.typeName, forKey: .type); try c.encode(id, forKey: .id)
        if let p = parentId { try c.encode(p, forKey: .parentId) } else { try c.encodeNil(forKey: .parentId) }
        try c.encode(ISO.format(timestamp), forKey: .timestamp)
        switch kind {
        case .message(let m): try c.encode(m, forKey: .message)
        case .thinkingLevelChange(let l): try c.encode(l.rawValue, forKey: .thinkingLevel)
        case .modelChange(let p, let m): try c.encode(p, forKey: .provider); try c.encode(m, forKey: .modelId)
        case .usage(let u):
            try c.encode(u.kind, forKey: .kind); try c.encode(u.provider, forKey: .provider); try c.encode(u.model, forKey: .model)
            try c.encode(u.usage, forKey: .usage); try c.encodeIfPresent(u.note, forKey: .note)
        case .compaction(let x):
            try c.encode(x.summary, forKey: .summary); try c.encode(x.firstKeptEntryId, forKey: .firstKeptEntryId); try c.encode(x.tokensBefore, forKey: .tokensBefore)
            try c.encodeIfPresent(x.details, forKey: .details); try c.encodeIfPresent(x.usage, forKey: .usage)
            try c.encodeIfPresent(x.fromHook, forKey: .fromHook); try c.encodeIfPresent(x.systemMessage, forKey: .systemMessage)
        case .branchSummary(let x):
            try c.encode(x.fromId, forKey: .fromId); try c.encode(x.summary, forKey: .summary); try c.encodeIfPresent(x.details, forKey: .details)
            try c.encodeIfPresent(x.usage, forKey: .usage); try c.encodeIfPresent(x.fromHook, forKey: .fromHook)
        case .custom(let t, let data): try c.encode(t, forKey: .customType); try c.encodeIfPresent(data, forKey: .data)
        case .customMessage(let m):
            try c.encode(m.customType, forKey: .customType); try c.encode(m.content, forKey: .content)
            try c.encodeIfPresent(m.details, forKey: .details); try c.encode(m.display, forKey: .display)
        case .contextEdit(let t, let r):
            try c.encode(t, forKey: .targetId); if let r { try c.encode(r, forKey: .replacement) } else { try c.encodeNil(forKey: .replacement) }
        case .label(let t, let l): try c.encode(t, forKey: .targetId); try c.encodeIfPresent(l, forKey: .label)
        case .sessionInfo(let n): try c.encodeIfPresent(n, forKey: .name)
        }
    }

    public var message: AgentMessage? { if case .message(let m) = kind { m } else { nil } }
}

/// ISO-8601 with milliseconds, as JavaScript's `toISOString()`.
enum ISO {
    static func format(_ d: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: d)
    }
    static func parse(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]; return f.date(from: s)
    }
}

public struct SessionContext: Sendable {
    public var messages: [AgentMessage]
    public var thinkingLevel: ThinkingLevel
    public var model: (provider: String, modelId: String)?
}

public struct SessionHandle: Hashable, Sendable { public var id: String; public init(id: String) { self.id = id } }
