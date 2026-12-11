import CryptoKit
import Foundation

// ANet Inbox contract 1.1, the subset a phone that pulls (feature `pull`) reads and writes. The phone is never called: it fetches what
// the Inbox queued for it with `inbox.query/1` op `sync`, and sends answers, its own messages and task operations with `message.send/1`.
// Field names and meanings follow the Inbox's published contract (`contract/contract.go`, docs `topics/contract.rst`). Receivers ignore
// fields they do not know; the enumerations of 1.1 (`task.app`, `status.ev`, `ask.form`, `answer.via`) are read as plain strings.

public enum InboxWire {
    public static let contract = "1.1"
    public static let capMessage = "message.send/1"
    public static let capPair = "inbox.pair/1"
    public static let capQuery = "inbox.query/1"
    /// What this phone declares: it shows requests, results and progress, reads the task object, answers questions and multi-selects,
    /// and fetches its messages. No `read`, `context` or `voice`.
    public static let phoneFeatures = ["ask", "result", "status", "task", "question", "multi", "pull"]
    /// Longest life of a request, seconds (contract `MaxTTL`): the bound of a `timed` scope.
    public static let maxTTL: Int64 = 24 * 3600
}

public struct InboxTaskObject: Codable, Sendable, Hashable {
    public var trust: Int?
    public var due: Int64?
    public var op: String?
    public var ctx: [String]?
    public var title: String?
    public var app: String?
    public var from: String?
    public var host: String?
    public var started: Int64?
    public var after: String?
    public init(op: String? = nil, title: String? = nil, app: String? = nil, from: String? = nil, host: String? = nil, started: Int64? = nil, after: String? = nil) {
        self.op = op; self.title = title; self.app = app; self.from = from; self.host = host; self.started = started; self.after = after
    }
}

public struct InboxStatus: Codable, Sendable, Hashable {
    public var state: String
    public var step: String?
    public var n: Int?
    public var of: Int?
    public var ev: String?
    public var pct: Int?
    public var ask: String?
    public init(state: String, step: String? = nil, n: Int? = nil, of: Int? = nil, ev: String? = nil, pct: Int? = nil, ask: String? = nil) {
        self.state = state; self.step = step; self.n = n; self.of = of; self.ev = ev; self.pct = pct; self.ask = ask
    }
}

public struct InboxResult: Codable, Sendable, Hashable {
    public var state: String
    public var more: Bool?
    public init(state: String, more: Bool? = nil) { self.state = state; self.more = more }
}

public struct InboxRange: Codable, Sendable, Hashable {
    public var min: Int
    public var max: Int
    public init(min: Int, max: Int) { self.min = min; self.max = max }
}

public struct InboxQOption: Codable, Sendable, Hashable {
    public var label: String
    public var desc: String?
    public init(label: String, desc: String? = nil) { self.label = label; self.desc = desc }
}

public struct InboxQuestion: Codable, Sendable, Hashable {
    public var text: String
    public var header: String?
    public var options: [InboxQOption]?
    public var multi: Bool?
    public var free: Int?
    public init(text: String, header: String? = nil, options: [InboxQOption]? = nil, multi: Bool? = nil, free: Int? = nil) {
        self.text = text; self.header = header; self.options = options; self.multi = multi; self.free = free
    }
}

public struct InboxAsk: Codable, Sendable, Hashable {
    public var type: String
    public var risk: Int
    public var kind: String?
    public var category: String?
    public var expires: Int64
    public var options: [String]
    public var deny: Int
    public var scopes: [String]?
    public var reason: String?
    public var detail: String?
    public var preview: String?
    public var form: String?
    public var free: Int?
    public var multi: InboxRange?
    public var questions: [InboxQuestion]?
    public var `default`: Int?
    public var src: String?
    public var quiet: Bool?

    public init(type: String, risk: Int, kind: String? = nil, category: String? = nil, expires: Int64, options: [String], deny: Int, scopes: [String]? = nil,
                reason: String? = nil, detail: String? = nil, preview: String? = nil, form: String? = nil, free: Int? = nil, multi: InboxRange? = nil,
                questions: [InboxQuestion]? = nil, src: String? = nil) {
        self.type = type; self.risk = risk; self.kind = kind; self.category = category; self.expires = expires; self.options = options; self.deny = deny
        self.scopes = scopes; self.reason = reason; self.detail = detail; self.preview = preview; self.form = form; self.free = free; self.multi = multi
        self.questions = questions; self.src = src
    }

    public static let approval = "approval", choice = "choice", context = "context"
    /// Forms of 1.1. `confirm` and `plan` are approvals; the others are choices.
    public static let formConfirm = "confirm", formPlan = "plan", formQuestion = "question", formMulti = "multi", formQuestions = "questions",
                      formElicitation = "elicitation"

    /// High risk: risk 2, or raw private content leaving the owner (`p0raw`), whatever the stated risk.
    public var isHighRisk: Bool { risk >= 2 || kind == "p0raw" }
    /// An approval (including a confirmation and a plan) goes to the pending tray as `approval`; everything else is a question
    /// (`clarify`): choices, multi-selects, questions in free text, several questions.
    public var isApproval: Bool { type == Self.approval }
    public var freeBytes: Int { max(0, free ?? 0) }
}

public struct InboxAnswer: Codable, Sendable, Hashable {
    public var choice: Int?
    public var scope: String?
    public var until: Int64?
    public var hold: Bool?
    public var auth: String?
    public var text: String?
    public var choices: [Int]?
    public var values: [[String]]?
    public var via: String?
    public init(choice: Int? = nil, scope: String? = nil, until: Int64? = nil, hold: Bool? = nil, auth: String? = nil, text: String? = nil,
                choices: [Int]? = nil, values: [[String]]? = nil, via: String? = nil) {
        self.choice = choice; self.scope = scope; self.until = until; self.hold = hold; self.auth = auth; self.text = text
        self.choices = choices; self.values = values; self.via = via
    }
}

public struct InboxClose: Codable, Sendable, Hashable {
    public var reason: String
    public var by: String?
    public var choice: Int?
    public init(reason: String, by: String? = nil, choice: Int? = nil) { self.reason = reason; self.by = by; self.choice = choice }
}

/// The argument object of `message.send/1`, in both directions.
public struct InboxMessage: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: String
    public var at: Int64
    public var text: String?
    public var replyTo: String?
    public var thread: String?
    public var agent: String?
    public var pri: Int?
    public var title: String?
    public var task: InboxTaskObject?
    public var status: InboxStatus?
    public var result: InboxResult?
    public var ask: InboxAsk?
    public var answer: InboxAnswer?
    public var close: InboxClose?

    enum CodingKeys: String, CodingKey {
        case id, kind, at, text, thread, agent, pri, title, task, status, result, ask, answer, close
        case replyTo = "reply_to"
    }

    public init(id: String, kind: String, at: Int64, text: String? = nil, replyTo: String? = nil, thread: String? = nil, agent: String? = nil,
                pri: Int? = nil, title: String? = nil, task: InboxTaskObject? = nil, status: InboxStatus? = nil, result: InboxResult? = nil,
                ask: InboxAsk? = nil, answer: InboxAnswer? = nil, close: InboxClose? = nil) {
        self.id = id; self.kind = kind; self.at = at; self.text = text; self.replyTo = replyTo; self.thread = thread; self.agent = agent
        self.pri = pri; self.title = title; self.task = task; self.status = status; self.result = result; self.ask = ask; self.answer = answer; self.close = close
    }

    /// Priority: 0 silent (stored only), 1 normal (the default), 2 urgent.
    public var priority: Int { pri ?? 1 }
}

/// Message kinds.
public enum InboxKind {
    public static let text = "text", notice = "notice", task = "task", answer = "answer", ask = "ask", status = "status", result = "result",
                      close = "close", quick = "quick", voice = "voice", read = "read"
}

/// The provider's answer to `message.send/1`.
public struct InboxAck: Codable, Sendable, Hashable {
    public var id: String
    public var state: String
    public var task: String?
    public var accepted: Bool?
    public var reason: String?
    public var by: String?
    public var choice: Int?
    public init(id: String, state: String = "delivered", task: String? = nil, accepted: Bool? = nil, reason: String? = nil, by: String? = nil, choice: Int? = nil) {
        self.id = id; self.state = state; self.task = task; self.accepted = accepted; self.reason = reason; self.by = by; self.choice = choice
    }
}

/// Reasons of refusal in an acknowledgement (contract 1.0 and 1.1).
public enum InboxReason {
    public static let closed = "closed", expired = "expired", notOwner = "not_owner", needsHold = "needs_hold", scopeNotAllowed = "scope_not_allowed",
                      badChoice = "bad_choice", unknown = "unknown_request", remoteSurface = "remote_surface", textRequired = "text_required",
                      badValues = "bad_values", textTooLong = "text_too_long", taskEnded = "task_ended"
}

// MARK: Queries

/// The argument object of `inbox.query/1`.
public struct InboxQuery: Codable, Sendable, Hashable {
    public var op: String
    public var id: String?
    public var state: String?
    public var since: Int64?
    public var limit: Int?
    public var contract: String?
    public var features: [String]?
    public var name: String?
    public init(op: String, id: String? = nil, state: String? = nil, since: Int64? = nil, limit: Int? = nil, contract: String? = nil, features: [String]? = nil, name: String? = nil) {
        self.op = op; self.id = id; self.state = state; self.since = since; self.limit = limit; self.contract = contract; self.features = features; self.name = name
    }
    public static func sync(since: Int64) -> InboxQuery { InboxQuery(op: "sync", since: since) }
    public static func hello(name: String) -> InboxQuery { InboxQuery(op: "hello", contract: InboxWire.contract, features: InboxWire.phoneFeatures, name: name) }
}

/// The answer to op `sync`. Messages the phone cannot read are skipped (and acknowledged with the cursor like the others).
public struct InboxSyncReply: Decodable, Sendable {
    public var messages: [InboxMessage]
    public var cursor: Int64
    public var more: Bool
    /// Entries that did not decode as a message.
    public var unreadable = 0

    enum CodingKeys: String, CodingKey { case messages, cursor, more }
    private struct Lenient: Decodable {
        let m: InboxMessage?
        init(from d: Decoder) throws { m = try? InboxMessage(from: d) }
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent([Lenient].self, forKey: .messages) ?? []
        messages = raw.compactMap(\.m)
        unreadable = raw.count - messages.count
        cursor = try c.decodeIfPresent(Int64.self, forKey: .cursor) ?? 0
        more = try c.decodeIfPresent(Bool.self, forKey: .more) ?? false
    }
    public init(messages: [InboxMessage], cursor: Int64, more: Bool) { self.messages = messages; self.cursor = cursor; self.more = more }
}

/// What an Inbox says about itself (`hello`, `inbox.pair/1`).
public struct InboxInfo: Codable, Sendable, Hashable {
    public var aid: String
    public var name: String
    public var version: String?
    public var contract: String?
    public var features: [String]?
    public init(aid: String, name: String, version: String? = nil, contract: String? = nil, features: [String]? = nil) {
        self.aid = aid; self.name = name; self.version = version; self.contract = contract; self.features = features
    }
}

public struct InboxHelloReply: Codable, Sendable, Hashable {
    public var inbox: InboxInfo
    public var time: Int64?
}

/// A task as op `tasks` lists it.
public struct InboxTaskInfo: Codable, Sendable, Hashable {
    public var id: String
    public var thread: String
    public var title: String
    public var text: String?
    public var state: String
    public var app: String?
    public var agent: String?
    public var from: String?
    public var after: String?
    public var created: Int64
    public var updated: Int64
    public var progress: InboxStatus?
    public var result: String?
    public var waiting: [String]?
}

/// One task with what belongs to it (op `task`).
public struct InboxTaskDetail: Decodable, Sendable {
    public struct Stored: Decodable, Sendable { public var dir: String; public var received: Int64?; public var message: InboxMessage? }
    public struct Input: Decodable, Sendable { public var id: String; public var text: String; public var at: Int64; public var from: String? }
    public var task: InboxTaskInfo
    public var messages: [Stored]
    public var asks: [InboxMessage]
    public var inputs: [Input]

    enum CodingKeys: String, CodingKey { case task, messages, asks, inputs }
    private struct LenientStored: Decodable {
        let s: Stored?
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            let m = try? c.decode(InboxMessage.self, forKey: .message)
            s = Stored(dir: (try? c.decode(String.self, forKey: .dir)) ?? "", received: try? c.decode(Int64.self, forKey: .received), message: m)
        }
        enum K: String, CodingKey { case dir, received, message }
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        task = try c.decode(InboxTaskInfo.self, forKey: .task)
        messages = (try c.decodeIfPresent([LenientStored].self, forKey: .messages) ?? []).compactMap(\.s)
        asks = (try? c.decodeIfPresent([InboxMessage].self, forKey: .asks)) ?? []
        inputs = (try? c.decodeIfPresent([Input].self, forKey: .inputs)) ?? []
    }
}

// MARK: Pairing

/// The pairing text an Inbox shows as text and QR code: `anet-inbox:1;aid=<Inbox AID>;code=<code>;name=<name>;exp=<Unix seconds>`.
public struct InboxPairText: Sendable, Hashable {
    public var aid: String
    public var code: String
    public var name: String
    public var exp: Int64

    public init(aid: String, code: String, name: String, exp: Int64) { self.aid = aid; self.code = InboxPairText.normalize(code); self.name = name; self.exp = exp }

    public static let prefix = "anet-inbox:1;"

    /// Whether `s` looks like a pairing text of an Inbox (the Pair drawer tells it apart from an `anethi://pair` invite).
    public static func matches(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(prefix) }

    public enum ParseError: Error, Equatable { case notInboxText, invalid }

    /// Go `ParsePairText`: the fields in any order; the AID a `b…` CID of at least 40 characters; the code 10 characters after
    /// normalising (spaces and dashes removed, upper case).
    public static func parse(_ s: String) throws -> InboxPairText {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix(prefix) else { throw ParseError.notInboxText }
        var aid = "", code = "", name = "", exp: Int64 = 0
        for field in t.dropFirst(prefix.count).split(separator: ";", omittingEmptySubsequences: false) {
            let kv = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let k = String(kv[0]), v = kv.count > 1 ? String(kv[1]) : ""
            switch k {
            case "aid": aid = v
            case "code": code = normalize(v)
            case "name": name = v
            case "exp": exp = Int64(v) ?? 0
            default: break
            }
        }
        guard aid.hasPrefix("b"), aid.count >= 40, code.count == 10 else { throw ParseError.invalid }
        return InboxPairText(aid: aid, code: code, name: String(name.prefix(64)), exp: exp)
    }

    /// Spaces and dashes removed, upper case (Go `NormalizeCode`).
    public static func normalize(_ code: String) -> String { code.uppercased().filter { $0 != " " && $0 != "-" } }

    /// Whether the pairing window the text names has closed. A text without a time never expires here; the Inbox decides.
    public func isExpired(now: Date) -> Bool { exp > 0 && Int64(now.timeIntervalSince1970) > exp }

    /// The proof for `inbox.pair/1`: HMAC-SHA256 keyed with the normalised code over `"anet-inbox-pair/1" 0x00 device AID 0x00 Inbox AID`,
    /// base64url without padding. The code itself never travels.
    public static func proof(code: String, deviceAID: String, inboxAID: String) -> String {
        var msg = Data("anet-inbox-pair/1".utf8)
        msg.append(0); msg.append(Data(deviceAID.utf8)); msg.append(0); msg.append(Data(inboxAID.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: Data(normalize(code).utf8)))
        return Data(mac).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// `inbox.pair/1`: `devices[0]` is the caller.
public struct InboxPairArgs: Codable, Sendable, Hashable {
    public struct Device: Codable, Sendable, Hashable {
        public var aid: String
        public var kind: String
        public var name: String
        public var features: [String]
        public var contract: String
    }
    public var proof: String
    public var devices: [Device]
    public static func phone(proof: String, aid: String, name: String) -> InboxPairArgs {
        InboxPairArgs(proof: proof, devices: [Device(aid: aid, kind: "phone", name: name, features: InboxWire.phoneFeatures, contract: InboxWire.contract)])
    }
}

public struct InboxPairReply: Codable, Sendable, Hashable {
    public var ok: Bool
    public var inbox: InboxInfo
}

// MARK: Identifiers

public enum InboxIDs {
    private static let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
    /// A message id of this phone: `m-` and 16 characters of lower-case base32 (80 random bits), like the Inbox's own ids.
    public static func newMessageID() -> String {
        var g = SystemRandomNumberGenerator()
        return "m-" + String((0..<16).map { _ in alphabet[Int(g.next() % 32)] })
    }
    /// A short stable key for one Inbox (its AID), used in local identifiers: 8 hex characters of SHA-256.
    public static func key(_ inboxAID: String) -> String {
        SHA256.hash(data: Data(inboxAID.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}
