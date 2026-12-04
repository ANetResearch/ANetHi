import Foundation
import HiAgentCore
import HiCore

/// What `authorize` decided, before any storage is touched. Pure, so the matrix is testable without a host.
public enum PolicyVerdict: Sendable, Equatable {
    case allow
    case block(reason: String)
    case needsApproval(ApprovalSpec)
}

public struct ApprovalSpec: Sendable, Equatable {
    public var summary: String
    public var category: String
    public var detail: String?
    public var reason: String?
    public var risk: Int
    public var kind: ApprovalRecord.Kind
    public init(summary: String, category: String, detail: String? = nil, reason: String? = nil, risk: Int = 1, kind: ApprovalRecord.Kind = .normal) {
        self.summary = summary; self.category = category; self.detail = detail; self.reason = reason; self.risk = risk; self.kind = kind
    }
}

/// The single decision point (Doc12 s10.1). Visibility is enforced twice: absent from the tool array below `minTrust`, and refused here.
public enum PolicyEngine {
    public static let selfParking: Set<String> = ["request_approval"]
    /// Tools the owner consented to in Settings (doc 31 2.3): `paint_card` sends only a validated scene, and the tool is absent from the
    /// tool array when the Paint cards switch is off. Checked before the `openWorld` branch; Locked Hi still blocks (that branch runs first).
    public static let ownerConsented: Set<String> = ["paint_card"]

    public static func authorize(tool: some HiTool, args: JSONObject, effectiveTrust: TrustLevel, tainted: Bool, locked: Bool) -> PolicyVerdict {
        let ann = tool.annotations
        if locked { return tool.minTrust == .lookOnly && ann.readOnly ? .allow : .block(reason: "Hi is locked") }
        if effectiveTrust < tool.minTrust { return .block(reason: "Tool \(tool.name) not found") }
        if selfParking.contains(tool.name) { return .allow }
        if ownerConsented.contains(tool.name) { return .allow }
        // Web tools (round 5, doc 17 "Web tools and trust"): the owner's own request needs no approval (the query leaving the phone is the
        // point of a research task). A run started by content from another party (attached OCR, a shared page) asks for every call, so a
        // planted instruction cannot send the owner's data out in a query or a URL. Peer runs never have them.
        if HiToolSet.webTools.contains(tool.name) {
            return tainted ? .needsApproval(ApprovalSpec(summary: "Allow Hi to \(HiToolSet.phrase(for: tool.name))", category: "send", reason: "Started by content from another party")) : .allow
        }
        if ann.readOnly { return .allow }
        if ann.openWorld {
            return .needsApproval(ApprovalSpec(summary: "Allow Hi to \(HiToolSet.phrase(for: tool.name))", category: "send", reason: tainted ? "Started by content from another party" : "Sends data off this phone"))
        }
        if tainted {
            return .needsApproval(ApprovalSpec(summary: "Allow Hi to \(HiToolSet.phrase(for: tool.name))", category: "files", reason: "Started by content from another party"))
        }
        return .allow
    }

    /// Bound to the run and the tool call as well as the arguments: a replay of the same call finds its own decision, but a later call
    /// (same run or another) with identical arguments always asks again. Only grants (`ApprovalPolicy`) outlive a call.
    public static func approvalID(runID: String, toolCallID: String, tool: String, args: JSONObject) -> String {
        "appr_" + String(Digest.sha256Hex(runID + "\n" + toolCallID + "\n" + tool + "\n" + JSONValue.object(args).canonicalString).prefix(24))
    }
}

/// The approval round trip shared by the gate and by `request_approval` (Doc12 s7.2): idempotent, deadlines memoized in `h_signal`.
public struct ApprovalFlow: Sendable {
    public enum Resolution: Sendable, Equatable {
        case allowed(ApprovalScope), denied, expired
        case pending(key: String, until: Date?)
    }
    let host: any HiHost
    let signals: SignalStore
    let clock: @Sendable () -> Date
    public static let lifetime: TimeInterval = 24 * 3600
    public init(host: any HiHost, signals: SignalStore, clock: @escaping @Sendable () -> Date) { self.host = host; self.signals = signals; self.clock = clock }

    public func resolve(id: String, spec: ApprovalSpec, runID: String, goal: String, trustCap: Int, preview: String?) async -> Resolution {
        let key = "approval:" + id
        let now = clock()
        let until = (try? signals.register(key: key, kind: "approval", expiresAt: now.addingTimeInterval(Self.lifetime))) ?? nil
        await host.ensureRunTask(runID: runID, goal: goal, trust: TrustLevel(clamping: min(trustCap, TrustLevel.askEveryStep.rawValue)))
        let payload = ApprovalPayloadInfo(category: spec.category, detail: spec.detail, reason: spec.reason, preview: preview.map { RedactionSession().redactSync($0).text })
        let rec = ApprovalRecord(id: id, taskID: "hrun_" + runID, summary: RedactionSession().redactSync(spec.summary).text, risk: spec.risk, kind: spec.kind,
                                 payload: payload.encoded(), state: .waiting, expiresAt: until ?? now.addingTimeInterval(Self.lifetime), createdAt: now)
        await host.insertApproval(rec)
        guard let stored = await host.approval(id) else { return .denied }
        // T2/T3: auto-resolve (never for hold-to-confirm or raw sends). Recorded like any decision, but no Face ID prompt and no park.
        if stored.state == .waiting, let scope = await host.autoScope(runID: runID, approval: stored, now: now) {
            await host.markApproval(id, state: .allowed, scope: scope)
            _ = try? signals.deliver(key: key, kind: "approval", value: ["allow": true, "scope": .string(scope.rawValue)])
        }
        switch try? signals.read(key: key) {
        case .value(let v)?:
            guard v["allow"]?.boolValue == true else { return .denied }
            return .allowed(v["scope"]?.stringValue.flatMap(ApprovalScope.init(rawValue:)) ?? .once)
        case .expired?: return .expired
        default: break
        }
        // A decision recorded in the vault whose signal never arrived (bridge not wired, crash between): the record is the fallback.
        switch (await host.approval(id))?.state {
        case .allowed?: return .allowed((await host.approval(id))?.scope ?? .once)
        case .denied?: return .denied
        case .expired?: return .expired
        default: return .pending(key: key, until: until)
        }
    }
}

public extension PolicyEngine {
    /// The `beforeToolCall` hook for one run.
    static func gate(ctx: RunContext, tools: [any HiTool], host: any HiHost, signals: SignalStore, clock: @escaping @Sendable () -> Date,
                     effectiveTrust: @escaping @Sendable () async -> TrustLevel) -> @Sendable (BeforeToolCallContext) async -> GateDecision {
        let flow = ApprovalFlow(host: host, signals: signals, clock: clock)
        return { call in
            guard let tool = tools.first(where: { $0.name == call.toolCall.name }) else { return .block(reason: "Tool \(call.toolCall.name) not found") }
            let eff = await effectiveTrust()
            switch authorize(tool: tool, args: call.args, effectiveTrust: eff, tainted: ctx.tainted, locked: host.isLocked) {
            case .allow: return .allow
            case .block(let r): return .block(reason: r)
            case .needsApproval(var spec):
                var preview = JSONValue.object(call.args).canonicalString
                if tool.name == "send_task", let id = call.args["task_id"]?.stringValue, let t = await host.task(id) { preview = t.title; spec.summary = "Send task to " + (t.agent ?? "an agent") }
                let id = approvalID(runID: ctx.runID, toolCallID: call.toolCall.id, tool: tool.name, args: call.args)
                switch await flow.resolve(id: id, spec: spec, runID: ctx.runID, goal: ctx.goal, trustCap: ctx.trustCap, preview: preview) {
                case .allowed: return .allow
                case .denied: return .block(reason: "Not approved by user")
                case .expired: return .block(reason: "No approval in time")
                case .pending(let key, let until): return .park(.signal(keys: [key], until: until, checkpoint: nil))
                }
            }
        }
    }
}
