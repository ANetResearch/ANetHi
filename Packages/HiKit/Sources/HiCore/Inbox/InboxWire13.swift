import Foundation

// ANet Inbox contract 1.3 on the phone: the types that have no counterpart in 1.2. The cursor of a session, its transcript and the list
// of sessions (feature `live`); the subtasks of a session (feature `subtasks`); the projects and agent roles a task may be started in,
// and how a start ended (feature `start`); the device group (query `devices`, contract 1.0) for the ANet tab. Field names follow the
// Inbox's published contract (`contract/live.go`, `contract/schema/session.schema.json`, docs `topics/sessions.rst`); every answer is
// read leniently, as in 1.2.

/// A position in a session, its transcript or the list of sessions: the epoch (one numbering of the entries; it changes only when the
/// Inbox can no longer keep the numbers) and the revision of the last answer. Sent back as `since` to ask what changed after it.
public struct InboxCursor: Codable, Sendable, Hashable {
    public var epoch: String
    public var rev: Int64
    public init(epoch: String, rev: Int64) { self.epoch = epoch; self.rev = rev }

    /// The cursor of an answer: nil unless it names both an epoch and a revision.
    public static func from(epoch: String?, rev: Int64?) -> InboxCursor? {
        guard let e = epoch, !e.isEmpty, let r = rev, r >= 0 else { return nil }
        return InboxCursor(epoch: e, rev: r)
    }
}

/// The subtasks of a session by the state shown to the owner (a cancelled subtask counts as failed, a delegation not yet accepted as
/// working), and their open requests.
public struct InboxChildren: Codable, Sendable, Hashable {
    public var working: Int
    public var waiting: Int
    public var done: Int
    public var failed: Int
    public var asks: [String]
    public init(working: Int = 0, waiting: Int = 0, done: Int = 0, failed: Int = 0, asks: [String] = []) {
        self.working = working; self.waiting = waiting; self.done = done; self.failed = failed; self.asks = asks
    }
    enum CodingKeys: String, CodingKey { case working, waiting, done, failed, asks }
    /// Each count is read when it is a number (0 otherwise).
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        working = (try? c.decodeIfPresent(Int.self, forKey: .working)) ?? 0
        waiting = (try? c.decodeIfPresent(Int.self, forKey: .waiting)) ?? 0
        done = (try? c.decodeIfPresent(Int.self, forKey: .done)) ?? 0
        failed = (try? c.decodeIfPresent(Int.self, forKey: .failed)) ?? 0
        asks = (try? c.decodeIfPresent([String].self, forKey: .asks)) ?? []
    }
    /// The number of subtasks.
    public var total: Int { working + waiting + done + failed }
    /// Subtasks that still run or wait for the owner (the pill row's "working" count).
    public var open: Int { working + waiting }
}

// MARK: Starting work on a computer (feature `start`)

/// A project a task may be started in (the query `projects`): its key for `task.project`, the name shown, when it was last opened on
/// that computer (Unix seconds; 0 when not said), and whether it is the folder ANet Tasks (work without a project, listed first).
public struct InboxProject: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var opened: Int64
    public var tasks: Bool
    public init(id: String, name: String, opened: Int64 = 0, tasks: Bool = false) { self.id = id; self.name = name; self.opened = opened; self.tasks = tasks }
    enum CodingKeys: String, CodingKey { case id, name, opened, tasks }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? id
        opened = (try? c.decodeIfPresent(Int64.self, forKey: .opened)) ?? 0
        tasks = (try? c.decodeIfPresent(Bool.self, forKey: .tasks)) ?? false
    }
    public var openedAt: Date? { opened > 0 ? Date(timeIntervalSince1970: TimeInterval(opened)) : nil }
}

/// An agent role a task may name (`task.role`).
public struct InboxRole: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// The answer to `projects`: the projects (ANet Tasks first, then the most recently opened), the roles, and the application that runs
/// new tasks there (`anet-one`, or empty when the Inbox's own agents take them; the lists are then empty). Entries that do not decode
/// are skipped.
public struct InboxProjectsReply: Decodable, Sendable {
    public var projects: [InboxProject]
    public var roles: [InboxRole]
    public var app: String
    enum CodingKeys: String, CodingKey { case projects, roles, app }
    private struct LenientProject: Decodable { let p: InboxProject?; init(from d: Decoder) throws { p = try? InboxProject(from: d) } }
    private struct LenientRole: Decodable { let r: InboxRole?; init(from d: Decoder) throws { r = try? InboxRole(from: d) } }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        projects = ((try? c.decodeIfPresent([LenientProject].self, forKey: .projects)) ?? []).compactMap(\.p)
        roles = ((try? c.decodeIfPresent([LenientRole].self, forKey: .roles)) ?? []).compactMap(\.r)
        app = (try? c.decodeIfPresent(String.self, forKey: .app)) ?? ""
    }
    public init(projects: [InboxProject], roles: [InboxRole] = [], app: String = "") { self.projects = projects; self.roles = roles; self.app = app }
}

/// How starting a task on a computer ended (`task.op` `new`).
public enum InboxStartOutcome: Sendable, Equatable {
    /// The computer took the task. The value is the local task id (`inbt_<key>_<message id>`): open it, it is listed under Working, and
    /// the computer's messages about it arrive with the sync.
    case started(String)
    /// The computer, or this phone before sending, refused: the reason code (see `InboxStartRefusal`). The task is listed as Failed.
    case refused(String)
    /// No answer, or the node cannot call now. Nothing is listed: the task may or may not have arrived, and if it did, its messages
    /// bring it here with the sync.
    case unavailable
}

/// A refusal of a start in the owner's terms, for the copy of the task screen ("Not started: {reason}").
public enum InboxStartRefusal: Sendable, Equatable {
    /// The computer does not list the project (a folder is added on the computer itself, in ANet One).
    case unknownProject
    /// The computer does not list the agent role.
    case unknownRole
    /// The computer does not take work from this device (a card, a registrar, another person's computer).
    case notOwner
    /// The computer does not offer starting work in a project (contract 1.3, feature `start`): use the path without a project.
    case notSupported
    /// No text to send.
    case emptyText
    /// Lock Hi is on.
    case locked
    /// Any other code (`bad_task`, `text_too_long`, `duplicate`, …).
    case other(String)

    public init(code: String) {
        switch code {
        case InboxReason.unknownProject: self = .unknownProject
        case InboxReason.unknownRole: self = .unknownRole
        case InboxReason.notOwner: self = .notOwner
        case InboxReason.notSupported, InboxReason.badOp: self = .notSupported
        case InboxReason.textRequired: self = .emptyText
        case InboxANetClient.locked: self = .locked
        default: self = .other(code)
        }
    }

    /// A key of the app's catalog for the reason (the copy is the app's; `task.notStarted` takes it as its argument).
    public var copyKey: String {
        switch self {
        case .unknownProject: "newTask.refused.unknownProject"
        case .unknownRole: "newTask.refused.unknownRole"
        case .notOwner: "newTask.refused.notOwner"
        case .notSupported: "newTask.refused.notSupported"
        case .emptyText: "newTask.refused.emptyText"
        case .locked: "newTask.refused.locked"
        case .other: "newTask.refused.other"
        }
    }
}

// MARK: Following a task on screen

/// A session followed while its task is on screen: its local id (`inbs_<key>_<session key>`). `InboxCenter.liveRef(for:)` finds it
/// for a task id of a turn.
public struct InboxSessionRef: Sendable, Hashable {
    public var id: String
    public init(_ id: String) { self.id = id }
}

// MARK: Devices (query `devices`)

/// A device of an Inbox's group (the query `devices`): its AID, kind (`phone`, `card`, `desktop`, `registrar`), name and when the Inbox
/// last heard from it (Unix seconds). `inbox` and `isThisPhone` are set on the phone: the Inbox that listed it, and whether it is this
/// phone itself.
public struct InboxDeviceInfo: Codable, Sendable, Hashable, Identifiable {
    public var aid: String
    public var kind: String
    public var name: String
    public var lastSeen: Int64
    public var inbox: String = ""
    public var isThisPhone = false
    public init(aid: String, kind: String, name: String, lastSeen: Int64 = 0, inbox: String = "", isThisPhone: Bool = false) {
        self.aid = aid; self.kind = kind; self.name = name; self.lastSeen = lastSeen; self.inbox = inbox; self.isThisPhone = isThisPhone
    }
    enum CodingKeys: String, CodingKey { case aid, kind, name, lastSeen = "last_seen" }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        aid = try c.decode(String.self, forKey: .aid)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        lastSeen = (try? c.decodeIfPresent(Int64.self, forKey: .lastSeen)) ?? 0
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(aid, forKey: .aid)
        try c.encode(kind, forKey: .kind)
        try c.encode(name, forKey: .name)
        try c.encode(lastSeen, forKey: .lastSeen)
    }
    public var id: String { aid }
    public static let phone = "phone", card = "card", desktop = "desktop", registrar = "registrar"
    public var isCard: Bool { kind == Self.card }
    public var isPhone: Bool { kind == Self.phone }
    /// What the ANet tab lists under Devices: the cards and the other phones (a desktop is a computer, a registrar has no surface).
    public var isListedDevice: Bool { (isCard || isPhone) && !isThisPhone }
    public var lastSeenAt: Date? { lastSeen > 0 ? Date(timeIntervalSince1970: TimeInterval(lastSeen)) : nil }
}

/// The answer to `devices`; entries that do not decode are skipped.
public struct InboxDevicesReply: Decodable, Sendable {
    public var devices: [InboxDeviceInfo]
    enum CodingKeys: String, CodingKey { case devices }
    private struct Lenient: Decodable { let d: InboxDeviceInfo?; init(from d: Decoder) throws { self.d = try? InboxDeviceInfo(from: d) } }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        devices = ((try? c.decodeIfPresent([Lenient].self, forKey: .devices)) ?? []).compactMap(\.d)
    }
}
