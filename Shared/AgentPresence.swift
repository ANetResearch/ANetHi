import ActivityKit
import Foundation
import HiDesign

// Agent presence: the data contract of the Live Activity / Dynamic Island that follows one agent run
// (docs/design/harness/17-agent-presence.md). Compiled into the app and the Widgets extension.
// Strings in `ContentState` are the agent's own text, already localised and already redacted by the app.
// State and place *labels* are looked up in the extension / app catalog (`hiL`), so a language switch re-renders them.

/// What the agent is doing right now. Order = the order of the design gallery.
nonisolated enum PresenceState: String, Codable, Hashable, CaseIterable, Sendable {
    case thinking, working, delegating, waiting, needsAttention, paused, completed, failed

    /// Key of the state word in the string catalog. Rule C7 of ia-spec: only the four states are shown (Needs you, Working, Done,
    /// Failed). Thinking, delegating, waiting on another step and a paused run all show Working; a paused run is told apart by its
    /// Resume control, not by a fifth state word.
    var labelKey: String {
        switch self {
        case .thinking, .working, .delegating, .waiting, .paused: "Working"
        case .needsAttention: "Needs you"
        case .completed: "state.done"
        case .failed: "state.failed"
        }
    }

    /// The one small glyph on the trailing side (Lucide, ICON-STD v1 size 16, never recoloured).
    var glyph: LucideIcon {
        switch self {
        case .thinking: .brain
        case .working: .loaderCircle
        case .delegating: .network
        case .waiting: .hourglass
        case .needsAttention: .circleAlert
        case .paused: .pause
        case .completed: .circleCheck
        case .failed: .circleX
        }
    }

    /// Interface red `#E60000` appears for this state only ("something is waiting for you").
    var usesAccent: Bool { self == .needsAttention }
    /// The run is over: no controls, the card can be dismissed.
    var isTerminal: Bool { self == .completed || self == .failed }
    /// `ActivityContent.relevanceScore`: when several activities compete for the compact island, the system shows the highest. Waiting-for-you wins.
    var relevance: Double {
        switch self {
        case .needsAttention: 1.0
        case .thinking, .working, .delegating: 0.6
        case .waiting, .paused: 0.4
        case .completed, .failed: 0.2
        }
    }
    /// The agent is actively executing (as opposed to waiting for a person, paused, or finished).
    var isRunning: Bool { self == .thinking || self == .working || self == .delegating }

    /// Controls this state can show, before the run's own `controls` mask is applied.
    var offeredControls: PresenceControls {
        switch self {
        case .thinking, .working, .delegating, .waiting: [.pause, .stop]
        case .needsAttention: [.stop]
        case .paused: [.resume, .stop]
        case .completed, .failed: []
        }
    }
}

/// Which of Pause / Resume / Stop the run supports ("where supported": a delegated run on another computer may not be pausable).
nonisolated struct PresenceControls: OptionSet, Codable, Hashable, Sendable {
    let rawValue: UInt8
    static let pause = PresenceControls(rawValue: 1)
    static let resume = PresenceControls(rawValue: 2)
    static let stop = PresenceControls(rawValue: 4)
    static let all: PresenceControls = [.pause, .resume, .stop]
}

/// Where the work happens (owner requirement 2: say which of the four it is, never imply it runs forever).
nonisolated struct PresencePlace: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Hashable, CaseIterable, Sendable {
        /// Running in the app process on this iPhone (app on screen).
        case phone
        /// Running on this iPhone with background time iOS granted (BGContinuedProcessingTask or a short grace period).
        case background
        /// Delegated to another ANet agent; `name` is that computer / agent.
        case remote
        /// Nothing is executing here; the checkpoint is saved and the run resumes when iOS or the user allows it.
        case suspended
    }
    var kind: Kind
    var name: String?

    static let phone = PresencePlace(kind: .phone, name: nil)
    static let background = PresencePlace(kind: .background, name: nil)
    static let suspended = PresencePlace(kind: .suspended, name: nil)
    static func remote(_ name: String) -> PresencePlace { PresencePlace(kind: .remote, name: PresenceLimits.clip(name, PresenceLimits.placeName, bytes: 96)) }
}

nonisolated enum PresenceLimits {
    static let taskTitle = 64
    static let stepLine = 96
    static let placeName = 32
    static let runID = 64
    static let approvalID = 64

    /// Cut to `n` characters (grapheme clusters) and to `maxBytes` of UTF-8, with an ellipsis. ActivityKit refuses the whole update above 4 KB,
    /// and a cluster can be 25 bytes (family emoji), so a character count alone does not bound the payload.
    static func clip(_ s: String, _ n: Int, bytes maxBytes: Int? = nil) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let budget = maxBytes ?? n * 4
        guard t.count > n || t.utf8.count > budget else { return t }
        var r = String(t.prefix(n - 1))
        while r.utf8.count > budget - 3, !r.isEmpty { r.removeLast() }     // 3 bytes for the ellipsis
        return r + "…"
    }
}

/// One Live Activity per agent run. `ActivityAttributes` are fixed at start; `ContentState` changes.
/// Attributes + state together must stay under 4 KB (`PresenceLimits`; `PresenceTests.worstCaseStaysUnderBudget`).
nonisolated struct AgentPresenceAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var state: PresenceState
        var taskTitle: String
        var stepLine: String
        /// `done` of `total` steps; nil when the plan has no known length (no bar is drawn).
        var progress: Progress?
        var place: PresencePlace
        var runID: String
        var updatedAt: Date
        /// Pause / Resume / Stop the run supports. Default: all (intersected with what the state offers).
        var controls: PresenceControls
        /// Set with `needsAttention` when the wait is an approval: low and medium risk get Deny / Allow once on the card.
        var approvalID: String?
        /// 0 low / 1 medium / 2 high. High risk never gets a button on a Live Activity (same rule as `AgentLiveActivity`).
        var risk: Int
        /// How many other unfinished runs exist besides the one shown (D6: one activity for the agent). nil / 0 = none.
        var others: Int?
        /// Two-tap Stop (doc 17 s7.4): the first tap arms it and the card says "Tap again to stop" for a few seconds. nil / false = not armed.
        /// Optional so a card started by an older build still decodes.
        var stopArmed: Bool?

        struct Progress: Codable, Hashable, Sendable {
            var done: Int
            var total: Int
            /// 0...1, nil if `total` is 0.
            var fraction: Double? { total > 0 ? min(1, max(0, Double(done) / Double(total))) : nil }
            init(done: Int, total: Int) { self.done = max(0, done); self.total = max(0, total) }
        }

        init(state: PresenceState, taskTitle: String, stepLine: String = "", progress: Progress? = nil, place: PresencePlace = .phone,
             runID: String, updatedAt: Date = Date(), controls: PresenceControls = .all, approvalID: String? = nil, risk: Int = 0, others: Int = 0,
             stopArmed: Bool = false) {
            self.state = state
            self.taskTitle = PresenceLimits.clip(taskTitle, PresenceLimits.taskTitle, bytes: 200)
            self.stepLine = PresenceLimits.clip(stepLine, PresenceLimits.stepLine, bytes: 300)
            self.progress = progress
            self.place = place
            self.runID = PresenceLimits.clip(runID, PresenceLimits.runID, bytes: 64)
            self.updatedAt = updatedAt
            self.controls = controls
            self.approvalID = approvalID.map { PresenceLimits.clip($0, PresenceLimits.approvalID, bytes: 64) }
            self.risk = risk
            self.others = others > 0 ? min(others, 99) : nil
            self.stopArmed = stopArmed ? true : nil
        }

        /// The first Stop tap happened; the next one stops the run.
        var isStopArmed: Bool { stopArmed == true && visibleControls.contains(.stop) }

        /// Other unfinished runs, 0 when none.
        var othersCount: Int { others ?? 0 }
        /// Buttons to draw: what the state offers, limited to what the run supports.
        var visibleControls: PresenceControls { state.offeredControls.intersection(controls) }
        /// Deep link the whole card opens (`widgetURL`).
        var deepLink: URL { URL(string: "hi://run/\(runID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? runID)") ?? URL(string: "hi://run")! }
    }

    /// When the run started (lock screen shows elapsed time with a system timer, which costs no updates).
    var startedAt: Date
    /// Display name of the agent that owns the run; nil = Hi itself.
    var agent: String?

    init(startedAt: Date = Date(), agent: String? = nil) {
        self.startedAt = startedAt
        self.agent = agent.map { PresenceLimits.clip($0, PresenceLimits.placeName, bytes: 96) }
    }
}

/// What a Live Activity button asks the app to do. The Intents run in the app process (`LiveActivityIntent`), so the app registers
/// its implementation in `HiRuntime.shared.presence` when the agent runtime starts; until then the buttons do nothing (and return false).
/// Implemented in the app-wiring phase on top of the run's checkpointed state; the contract is: each call is idempotent per `runID`
/// and returns whether the run accepted it.
@MainActor
protocol AgentPresenceControlling: AnyObject {
    func pause(runID: String) async -> Bool
    func resume(runID: String) async -> Bool
    func stop(runID: String) async -> Bool
    /// First tap on Stop (doc 17 s7.4): the card asks for a second tap for `PresenceStopArm.window` seconds, then disarms. Returns false for a
    /// run that is gone or already finished. The call returns when the window is over (it keeps the process alive that long).
    func armStop(runID: String) async -> Bool
    /// Lock Screen "Allow once" / "Deny" on a needs-attention card. `allowOnce` honours Settings > Agents > "Allow once from the Lock Screen"
    /// and never approves risk 2 and above; `deny` is always allowed (it only makes the agent do less).
    func allowOnce(approvalID: String) async -> Bool
    func deny(approvalID: String) async -> Bool
}

/// How long the armed Stop waits for the second tap.
nonisolated enum PresenceStopArm {
    static let window: TimeInterval = 5
}

extension AgentPresenceControlling {
    func armStop(runID: String) async -> Bool { false }
    func allowOnce(approvalID: String) async -> Bool { false }
    func deny(approvalID: String) async -> Bool { false }
}
