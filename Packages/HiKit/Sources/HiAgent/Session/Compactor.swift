import Foundation
import HiAgentCore

/// Compaction with the phone budgets of Doc12 s12: a 64k working budget (not the model's 1M window), reserve 8k, keep 12k.
/// The three numbers are guesses (R9); WP-C keeps them in HarnessSettings and passes them in.
public struct CompactionSettings: Sendable, Equatable {
    public var enabled = true
    public var contextBudget = 64_000
    public var reserveTokens = 8_000
    public var keepRecentTokens = 12_000
    public init(enabled: Bool = true, contextBudget: Int = 64_000, reserveTokens: Int = 8_000, keepRecentTokens: Int = 12_000) {
        self.enabled = enabled; self.contextBudget = contextBudget; self.reserveTokens = reserveTokens; self.keepRecentTokens = keepRecentTokens
    }
}

public struct CutPointResult: Sendable, Equatable {
    public var firstKeptEntryIndex: Int
    public var turnStartIndex: Int       // -1 when not splitting
    public var isSplitTurn: Bool
}

public struct CompactionPreparation: Sendable {
    public var firstKeptEntryId: String
    public var messagesToSummarize: [AgentMessage]
    public var turnPrefixMessages: [AgentMessage]
    public var isSplitTurn: Bool
    public var tokensBefore: Int
    public var previousSummary: String?
    public var systemMessage: SystemMessage?
}

public struct CompactionResult: Sendable {
    public var summary: String; public var firstKeptEntryId: String; public var tokensBefore: Int; public var usage: Usage?
}

/// Asks a model for a summary. Implementations MUST send the conversation through the privacy guard (spec 8.5).
public typealias Summarizer = @Sendable (_ conversation: String, _ prompt: String) async throws -> (text: String, usage: Usage?)

public enum Compactor {
    // MARK: token accounting

    private static let imageChars = 4800

    /// pi's `estimateTokens` is chars/4 and overestimates; for Chinese one character is about one token, so every CJK scalar
    /// counts 1 and other text chars/4 (Doc12 s12).
    public static func tokens(forText s: String, extraChars: Int = 0) -> Int {
        var cjk = 0, other = extraChars
        for u in s.unicodeScalars {
            if isCJK(u) { cjk += 1 } else { other += u.value > 0xFFFF ? 2 : 1 }
        }
        return cjk + (other + 3) / 4
    }

    static func isCJK(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x3040...0x30FF, 0xAC00...0xD7AF, 0x3000...0x303F, 0xFF00...0xFFEF, 0x20000...0x2FA1F: true
        default: false
        }
    }

    private static func contentTokens(_ c: [UserContent]) -> Int {
        var imgs = 0
        var text = ""
        for b in c { switch b { case .text(let x): text += x.text; case .image: imgs += 1 } }
        return tokens(forText: text, extraChars: imgs * imageChars)
    }

    public static func estimateTokens(_ m: AgentMessage) -> Int {
        switch m {
        case .custom(let c): return contentTokens(c.content)
        case .llm(let l):
            switch l {
            case .system(let s):
                var text = s.content
                for case let v? in (s.sections ?? [:]).values { text += v }
                var extra = 0
                if !s.toolsAdded.isEmpty, let d = try? JSONEncoder().encode(s.toolsAdded) { extra = String(decoding: d, as: UTF8.self).utf16.count }
                return tokens(forText: text, extraChars: extra)
            case .user(let u): return contentTokens(u.content)
            case .toolResult(let t): return contentTokens(t.content)
            case .assistant(let a):
                var text = ""
                var extra = 0
                for b in a.content {
                    switch b {
                    case .text(let t): text += t.text
                    case .thinking(let t): text += t.thinking
                    case .toolCall(let c): extra += c.name.utf16.count + JSONValue.object(c.arguments).canonicalString.utf16.count
                    }
                }
                return tokens(forText: text, extraChars: extra)
            }
        }
    }

    public static func contextTokens(_ u: Usage) -> Int { u.totalTokens != 0 ? u.totalTokens : u.input + u.output + u.cacheRead + u.cacheWrite }

    static func validUsage(_ m: AgentMessage) -> Usage? {
        guard let a = m.assistant, a.stopReason != .aborted, a.stopReason != .error, contextTokens(a.usage) > 0 else { return nil }
        return a.usage
    }

    public struct ContextEstimate: Sendable, Equatable { public var tokens: Int; public var usageTokens: Int; public var trailingTokens: Int; public var lastUsageIndex: Int? }

    /// Last assistant usage plus an estimate for later messages (pi `estimateContextTokens`).
    public static func estimateContextTokens(_ messages: [AgentMessage]) -> ContextEstimate {
        var usageIndex: Int?
        var usage: Usage?
        for i in stride(from: messages.count - 1, through: 0, by: -1) { if let u = validUsage(messages[i]) { usageIndex = i; usage = u; break } }
        guard let ui = usageIndex, let u = usage else {
            let e = messages.reduce(0) { $0 + estimateTokens($1) }
            return ContextEstimate(tokens: e, usageTokens: 0, trailingTokens: e, lastUsageIndex: nil)
        }
        let ut = contextTokens(u)
        let trailing = messages[(ui + 1)...].reduce(0) { $0 + estimateTokens($1) }
        return ContextEstimate(tokens: ut + trailing, usageTokens: ut, trailingTokens: trailing, lastUsageIndex: ui)
    }

    /// pi `shouldCompact`: `contextTokens > window - reserveTokens`. Hi passes `settings.contextBudget` as the window.
    public static func shouldCompact(contextTokens: Int, contextWindow: Int, settings: CompactionSettings) -> Bool {
        settings.enabled && contextTokens > contextWindow - settings.reserveTokens
    }
    public static func shouldCompact(contextTokens: Int, settings: CompactionSettings) -> Bool {
        shouldCompact(contextTokens: contextTokens, contextWindow: settings.contextBudget, settings: settings)
    }

    // MARK: cut points

    private static func isCutPoint(_ m: AgentMessage) -> Bool { if case .llm(.toolResult) = m { false } else { true } }
    private static func isTurnStart(_ m: AgentMessage) -> Bool {
        switch m { case .custom: true; case .llm(.user): true; default: false }
    }

    /// An entry with the messages it contributes to the model context (older compaction entries contribute none).
    public struct Projected: Sendable { public var entry: SessionEntry; public var messages: [AgentMessage] }

    public static func project(_ entries: [SessionEntry]) -> [Projected] {
        entries.enumerated().map { i, e in
            if case .compaction = e.kind, i > 0 { return Projected(entry: e, messages: []) }
            return Projected(entry: e, messages: SessionProjection.contextMessages(e))
        }
    }

    private static func isCompaction(_ e: SessionEntry) -> Bool { if case .compaction = e.kind { true } else { false } }
    private static func startsTurn(_ p: Projected) -> Bool { !isCompaction(p.entry) && p.messages.contains(where: isTurnStart) }

    public static func findTurnStartIndex(_ p: [Projected], from idx: Int, start: Int) -> Int {
        var i = idx
        while i >= start { if startsTurn(p[i]) { return i }; i -= 1 }
        return -1
    }

    /// Port of pi `findCutPoint`/`findProjectedCutPoint`: walk back from the newest accumulating estimated sizes until
    /// `keepRecentTokens`, cut at the closest valid cut point (user or assistant message, never a tool result).
    public static func findCutPoint(_ p: [Projected], startIndex: Int, endIndex: Int, keepRecentTokens: Int) -> CutPointResult {
        var cutPoints: [Int] = []
        for i in startIndex..<endIndex where !isCompaction(p[i].entry) && p[i].messages.contains(where: isCutPoint) { cutPoints.append(i) }
        guard let first = cutPoints.first else { return CutPointResult(firstKeptEntryIndex: startIndex, turnStartIndex: -1, isSplitTurn: false) }
        var acc = 0
        var cut = first
        var i = endIndex - 1
        while i >= startIndex {
            let t = p[i].messages.reduce(0) { $0 + estimateTokens($1) }
            if t != 0 {
                acc += t
                if acc >= keepRecentTokens { cut = cutPoints.first { $0 >= i } ?? cutPoints.last!; break }
            }
            i -= 1
        }
        while cut > startIndex {
            let prev = p[cut - 1]
            if isCompaction(prev.entry) || !prev.messages.isEmpty { break }
            cut -= 1
        }
        let st = startsTurn(p[cut])
        let turnStart = st ? -1 : findTurnStartIndex(p, from: cut, start: startIndex)
        return CutPointResult(firstKeptEntryIndex: cut, turnStartIndex: turnStart, isSplitTurn: !st && turnStart != -1)
    }

    // MARK: preparation

    /// `pathEntries` is the current branch, root first (`SessionProjection.path`). Returns nil when there is nothing to do
    /// (last entry is a compaction, or nothing before the cut).
    public static func prepare(pathEntries: [SessionEntry], settings: CompactionSettings) -> CompactionPreparation? {
        if let last = pathEntries.last, isCompaction(last) { return nil }
        let ctxEntries = SessionProjection.contextEntries(pathEntries, leaf: pathEntries.last.map { .id($0.id) } ?? .none)
        let projected = project(ctxEntries)
        var prevSummary: String?
        var boundaryStart = 0
        if let pi = projected.firstIndex(where: { isCompaction($0.entry) && !$0.messages.isEmpty }), case .compaction(let c) = projected[pi].entry.kind {
            prevSummary = c.summary; boundaryStart = pi + 1
        }
        let boundaryEnd = projected.count
        let allMessages = projected.flatMap(\.messages)
        let tokensBefore = estimateProjected(allMessages, pathEntries: pathEntries, projected: projected)
        let cut = findCutPoint(projected, startIndex: boundaryStart, endIndex: boundaryEnd, keepRecentTokens: settings.keepRecentTokens)
        guard cut.firstKeptEntryIndex < projected.count else { return nil }
        let firstKept = projected[cut.firstKeptEntryIndex].entry.id
        let historyEnd = cut.isSplitTurn ? cut.turnStartIndex : cut.firstKeptEntryIndex
        func conv(_ slice: ArraySlice<Projected>) -> [AgentMessage] {
            slice.flatMap { p in isCompaction(p.entry) ? [] : p.messages.filter { if case .llm(.system) = $0 { false } else { true } } }
        }
        let toSummarize = boundaryStart < historyEnd ? conv(projected[boundaryStart..<historyEnd]) : []
        let prefix = cut.isSplitTurn ? conv(projected[cut.turnStartIndex..<cut.firstKeptEntryIndex]) : []
        if toSummarize.isEmpty && prefix.isEmpty { return nil }
        return CompactionPreparation(firstKeptEntryId: firstKept, messagesToSummarize: toSummarize, turnPrefixMessages: prefix, isSplitTurn: cut.isSplitTurn,
                                     tokensBefore: tokensBefore, previousSummary: prevSummary, systemMessage: Transcript.currentSystemMessage(allMessages))
    }

    /// pi `estimateProjectedContextTokens`: usage recorded before the latest compaction no longer describes the context.
    private static func estimateProjected(_ messages: [AgentMessage], pathEntries: [SessionEntry], projected: [Projected]) -> Int {
        let est = estimateContextTokens(messages)
        if let ui = est.lastUsageIndex {
            var running = 0
            var usageEntryId: String?
            for p in projected {
                let next = running + p.messages.count
                if ui < next { usageEntryId = p.entry.id; break }
                running = next
            }
            let usageIdx = usageEntryId.flatMap { id in pathEntries.firstIndex { $0.id == id } } ?? -1
            let invalidating = pathEntries.lastIndex { isCompaction($0) } ?? -1
            if usageIdx > invalidating { return est.tokens }
        }
        var sysTokens = 0
        if let s = Transcript.currentSystemMessage(messages) { sysTokens = estimateTokens(.llm(.system(s))) }
        return sysTokens + messages.reduce(0) { if case .llm(.system) = $1 { return $0 }; return $0 + estimateTokens($1) }
    }

    // MARK: summarization (prompts verbatim from pi compaction.ts)

    public static let systemPrompt = """
    You are a context summarization assistant. Your task is to read a conversation between a user and an AI assistant, then produce a structured summary following the exact format specified.

    Do NOT continue the conversation. Do NOT respond to any questions in the conversation. ONLY output the structured summary.
    """

    static let summarizationPrompt = """
    The messages above are a conversation to summarize. Create a structured context checkpoint summary that another LLM will use to continue the work.

    Use this EXACT format:

    ## Goal
    [What is the user trying to accomplish? Can be multiple items if the session covers different tasks.]

    ## Constraints & Preferences
    - [Any constraints, preferences, or requirements mentioned by user]
    - [Or "(none)" if none were mentioned]

    ## Progress
    ### Done
    - [x] [Completed tasks/changes]

    ### In Progress
    - [ ] [Current work]

    ### Blocked
    - [Issues preventing progress, if any]

    ## Key Decisions
    - **[Decision]**: [Brief rationale]

    ## Next Steps
    1. [Ordered list of what should happen next]

    ## Critical Context
    - [Any data, examples, or references needed to continue]
    - [Or "(none)" if not applicable]

    Keep each section concise. Preserve exact file paths, function names, and error messages.
    """

    static let updatePrompt = """
    The messages above are NEW conversation messages to incorporate into the existing summary provided in <previous-summary> tags.

    Update the existing structured summary with new information. RULES:
    - PRESERVE all existing information from the previous summary
    - ADD new progress, decisions, and context from the new messages
    - UPDATE the Progress section: move items from "In Progress" to "Done" when completed
    - UPDATE "Next Steps" based on what was accomplished
    - PRESERVE exact file paths, function names, and error messages
    - If something is no longer relevant, you may remove it

    Use this EXACT format:

    ## Goal
    [Preserve existing goals, add new ones if the task expanded]

    ## Constraints & Preferences
    - [Preserve existing, add new ones discovered]

    ## Progress
    ### Done
    - [x] [Include previously done items AND newly completed items]

    ### In Progress
    - [ ] [Current work - update based on progress]

    ### Blocked
    - [Current blockers - remove if resolved]

    ## Key Decisions
    - **[Decision]**: [Brief rationale] (preserve all previous, add new)

    ## Next Steps
    1. [Update based on current state]

    ## Critical Context
    - [Preserve important context, add new if needed]

    Keep each section concise. Preserve exact file paths, function names, and error messages.
    """

    static let turnPrefixPrompt = """
    The messages above are earlier context from an ongoing conversation. Later messages are stored separately and do not need to be reconstructed.

    Create a concise checkpoint of the user's request and the progress shown above. This checkpoint will be placed before the later messages so the conversation can continue with the necessary context.

    ## Original Request
    [What did the user ask for?]

    ## Progress So Far
    - [Key decisions and work completed in these messages]

    ## Context Needed to Continue
    - [Information from these messages needed to understand the later work]

    Only summarize information explicitly present above. Do not infer or recreate later messages.
    """

    static let toolResultMaxChars = 2000

    /// pi `serializeConversation`: plain text so the model does not try to continue the conversation.
    public static func serialize(_ messages: [AgentMessage]) -> String {
        var parts: [String] = []
        for m in AgentLoopConfig.defaultConvertSync(messages) {
            switch m {
            case .user(let u): let c = u.content.joinedText; if !c.isEmpty { parts.append("[User]: \(c)") }
            case .assistant(let a):
                let calls = a.toolCalls.map { c in
                    "\(c.name)(" + c.arguments.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.canonicalString)" }.joined(separator: ", ") + ")"
                }
                if a.content.contains(where: { if case .text = $0 { true } else { false } }) { parts.append("[Assistant]: \(a.text)") }
                if !calls.isEmpty { parts.append("[Assistant tool calls]: \(calls.joined(separator: "; "))") }
            case .toolResult(let t):
                let c = t.content.joinedText
                if !c.isEmpty {
                    let body = c.count <= toolResultMaxChars ? c : String(c.prefix(toolResultMaxChars)) + "\n\n[... \(c.count - toolResultMaxChars) more characters truncated]"
                    parts.append("[Tool result]: \(body)")
                }
            case .system: break
            }
        }
        return parts.joined(separator: "\n\n")
    }

    static func summaryRequest(_ messages: [AgentMessage], previous: String?) -> (conversation: String, prompt: String) {
        var prompt = "<conversation>\n\(serialize(messages))\n</conversation>\n\n"
        if let previous { prompt += "<previous-summary>\n\(previous)\n</previous-summary>\n\n" }
        prompt += previous != nil ? updatePrompt : summarizationPrompt
        return (serialize(messages), prompt)
    }

    /// Builds the summary (history and, for a split turn, the turn prefix) through `summarize`. Pure of storage.
    public static func compact(_ prep: CompactionPreparation, summarize: Summarizer) async throws -> CompactionResult {
        var usage = Usage.zero
        func add(_ u: Usage?) { guard let u else { return }; usage.input += u.input; usage.output += u.output; usage.cacheRead += u.cacheRead; usage.cacheWrite += u.cacheWrite; usage.totalTokens += u.totalTokens }
        var summary: String
        if prep.isSplitTurn && !prep.turnPrefixMessages.isEmpty {
            var history = prep.previousSummary ?? "No prior history."
            if !prep.messagesToSummarize.isEmpty {
                let r = summaryRequest(prep.messagesToSummarize, previous: prep.previousSummary)
                let out = try await summarize(r.conversation, r.prompt); history = out.text; add(out.usage)
            }
            let conv = serialize(prep.turnPrefixMessages)
            let out = try await summarize(conv, "<conversation>\n\(conv)\n</conversation>\n\n\(turnPrefixPrompt)")
            add(out.usage)
            summary = "\(history)\n\n---\n\n**Turn Context (split turn):**\n\n\(out.text)"
        } else {
            let r = summaryRequest(prep.messagesToSummarize, previous: prep.previousSummary)
            let out = try await summarize(r.conversation, r.prompt); summary = out.text; add(out.usage)
        }
        return CompactionResult(summary: summary, firstKeptEntryId: prep.firstKeptEntryId, tokensBefore: prep.tokensBefore, usage: usage)
    }
}

extension AgentLoopConfig {
    /// Synchronous variant of `defaultConvert` for pure helpers.
    static func defaultConvertSync(_ messages: [AgentMessage]) -> [Message] {
        messages.compactMap { m in
            switch m {
            case .llm(let l): return l
            case .custom(let c): return .user(UserMessage(c.content, timestamp: c.timestamp))
            }
        }
    }
}
