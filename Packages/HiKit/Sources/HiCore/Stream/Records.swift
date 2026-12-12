import Foundation

// 迁移 v2 各表的行类型（design ux-v2 §9.2）。均为值类型，Sendable。

public struct AnnotationRecord: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case title, entity, suggest, rewrite, info }
    public enum State: String, Codable, Sendable { case shown, accepted, dismissed, ownInk }
    public var id: String
    public var memoryID: String?
    /// 被批注的条（mem_/ask_/task_…）。
    public var entryRef: String
    public var kind: Kind
    public var text: String
    /// rewrite：Hi 改写前的原话，用于「还原」。
    public var original: String?
    public var state: State
    public var createdAt: Date
    public init(id: String = Vault.newID("ann"), memoryID: String? = nil, entryRef: String, kind: Kind, text: String,
                original: String? = nil, state: State = .shown, createdAt: Date = Date()) {
        self.id = id; self.memoryID = memoryID; self.entryRef = entryRef; self.kind = kind; self.text = text
        self.original = original; self.state = state; self.createdAt = createdAt
    }
}

public struct AskRecord: Codable, Hashable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable { case searching, streaming, done, failed, local }
    public var id: String
    public var question: String
    public var rangeFrom: Date?
    public var rangeTo: Date?
    public var answer: String
    public var citationIDs: [String]
    /// 只存数量；占位符映射表永不入库（§9.4 隐私）。
    public var redactedCount: Int
    public var usedCount: Int
    public var blockedCount: Int
    public var model: String
    public var state: State
    public var supersededBy: String?
    public var failure: String?
    public var deletedAt: Date?
    public var createdAt: Date
    public init(id: String = Vault.newID("ask"), question: String, rangeFrom: Date? = nil, rangeTo: Date? = nil, answer: String = "",
                citationIDs: [String] = [], redactedCount: Int = 0, usedCount: Int = 0, blockedCount: Int = 0, model: String = "",
                state: State = .searching, supersededBy: String? = nil, failure: String? = nil, deletedAt: Date? = nil,
                createdAt: Date = Date()) {
        self.id = id; self.question = question; self.rangeFrom = rangeFrom; self.rangeTo = rangeTo; self.answer = answer
        self.citationIDs = citationIDs; self.redactedCount = redactedCount; self.usedCount = usedCount; self.blockedCount = blockedCount
        self.model = model; self.state = state; self.supersededBy = supersededBy; self.failure = failure
        self.deletedAt = deletedAt; self.createdAt = createdAt
    }
}

public struct TaskStep: Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case pending, running, waiting, done, failed }
    public var title: String
    public var state: State
    public init(title: String, state: State = .pending) { self.title = title; self.state = state }
}

public struct TaskRecord: Codable, Hashable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable { case draft, queued, sent, running, done, failed, cancelled }
    public var id: String
    public var sourceMemoryID: String?
    public var title: String
    public var agent: String?
    /// 信任档位 0–3（T1 默认）。
    public var trust: Int
    public var dueAt: Date?
    public var state: State
    public var steps: [TaskStep]
    public var resultMemoryID: String?
    public var deletedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    public init(id: String = Vault.newID("task"), sourceMemoryID: String? = nil, title: String, agent: String? = nil, trust: Int = 1,
                dueAt: Date? = nil, state: State = .draft, steps: [TaskStep] = [], resultMemoryID: String? = nil,
                deletedAt: Date? = nil, createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id; self.sourceMemoryID = sourceMemoryID; self.title = title; self.agent = agent; self.trust = trust
        self.dueAt = dueAt; self.state = state; self.steps = steps; self.resultMemoryID = resultMemoryID
        self.deletedAt = deletedAt; self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt
    }
}

public struct ApprovalRecord: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case normal, p0raw }
    public enum State: String, Codable, Sendable { case waiting, allowed, denied, expired }
    /// `session`: an ANet Inbox's request allowed for the rest of its Claude Code session (contract 1.2; the Inbox keeps the grant).
    public enum Scope: String, Codable, Sendable { case once, task, timed, session }
    public var id: String
    public var taskID: String
    public var summary: String
    /// 0 低 / 1 中 / 2 高。
    public var risk: Int
    public var kind: Kind
    /// 已脱敏的 JSON 载荷。
    public var payload: String
    public var memoryRefs: [String]
    public var state: State
    public var scope: Scope
    public var decidedAt: Date?
    public var expiresAt: Date
    public var createdAt: Date
    public init(id: String = Vault.newID("appr"), taskID: String, summary: String, risk: Int = 1, kind: Kind = .normal, payload: String = "{}",
                memoryRefs: [String] = [], state: State = .waiting, scope: Scope = .once, decidedAt: Date? = nil,
                expiresAt: Date? = nil, createdAt: Date = Date()) {
        self.id = id; self.taskID = taskID; self.summary = summary; self.risk = risk; self.kind = kind; self.payload = payload
        self.memoryRefs = memoryRefs; self.state = state; self.scope = scope; self.decidedAt = decidedAt
        self.expiresAt = expiresAt ?? createdAt.addingTimeInterval(24 * 3600)   // D5：默认 24h
        self.createdAt = createdAt
    }
}

public struct SettingEvent: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var key: String
    public var from: String
    public var to: String
    public var createdAt: Date
    public var undone: Bool
    public init(id: String = Vault.newID("set"), key: String, from: String, to: String, createdAt: Date = Date(), undone: Bool = false) {
        self.id = id; self.key = key; self.from = from; self.to = to; self.createdAt = createdAt; self.undone = undone
    }
}

public struct StreamMark: Codable, Hashable, Sendable, Identifiable {
    /// 规格列出 setup/permission/daynote/shotsSummarySeen；另有内部种类 `seen`（未读已读）、`dup`（截图重复计数）。
    public enum Kind: String, Codable, Sendable { case setup, permission, daynote, shotsSummarySeen, seen, dup }
    public var id: String
    public var kind: Kind
    public var key: String
    public var state: String
    public var payload: String
    public var createdAt: Date
    public init(id: String = Vault.newID("mark"), kind: Kind, key: String, state: String = "", payload: String = "", createdAt: Date = Date()) {
        self.id = id; self.kind = kind; self.key = key; self.state = state; self.payload = payload; self.createdAt = createdAt
    }
}
