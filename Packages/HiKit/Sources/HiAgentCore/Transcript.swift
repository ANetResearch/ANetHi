import Foundation

/// Transcript replay helpers (pi-ai utils/transcript.ts): system messages carry the prompt and tool declarations.
public enum Transcript {
    public static func initialSystemMessage(prompt: String?, tools: [ToolDecl], timestamp: Date = Date(timeIntervalSince1970: 0)) -> SystemMessage? {
        let hasPrompt = !(prompt ?? "").isEmpty
        if !hasPrompt && tools.isEmpty { return nil }
        return SystemMessage(content: prompt ?? "", toolsAdded: tools, timestamp: timestamp)
    }

    /// Tools available after applying every system-message delta in order.
    public static func currentTools(_ messages: [AgentMessage]) -> [ToolDecl] {
        var tools: [ToolDecl] = []
        for case .llm(.system(let s)) in messages {
            for n in s.toolsRemoved { tools.removeAll { $0.name == n } }
            for t in s.toolsAdded { tools.removeAll { $0.name == t.name }; tools.append(t) }
        }
        return tools
    }

    public static func currentTools(llm messages: [Message]) -> [ToolDecl] {
        currentTools(messages.map { .llm($0) })
    }

    /// pi `normalizeContext`: the replayed tool set travels with the messages.
    public static func normalize(_ messages: [Message]) -> TranscriptContext {
        TranscriptContext(messages: messages, tools: currentTools(llm: messages))
    }

    /// The system prompt text after replaying every system message (content joined by blank lines; sections appended).
    public static func currentSystemPrompt(_ messages: [Message]) -> String {
        var content: [String] = []
        var sections: [(String, String)] = []
        for case .system(let s) in messages {
            if !s.content.isEmpty { content.append(s.content) }
            for (name, v) in (s.sections ?? [:]).sorted(by: { $0.key < $1.key }) {
                sections.removeAll { $0.0 == name }
                if let text = v { sections.append((name, text)) }
            }
        }
        return (content + sections.map(\.1)).joined(separator: "\n\n")
    }

    /// pi `getCurrentSystemMessage`: replays every system message into one (content joined, sections patched, current tools).
    public static func currentSystemMessage(_ messages: [AgentMessage]) -> SystemMessage? {
        var content: [String] = []
        var sections: [String: String?] = [:]
        var order: [String] = []
        var ts: Date?
        for case .llm(.system(let s)) in messages {
            if ts == nil { ts = s.timestamp }
            if !s.content.isEmpty { content.append(s.content) }
            for (name, v) in (s.sections ?? [:]).sorted(by: { $0.key < $1.key }) {
                if let text = v { if sections[name] == nil { order.append(name) }; sections[name] = .some(text) }
                else { sections[name] = nil; order.removeAll { $0 == name } }
            }
        }
        let tools = currentTools(messages)
        if ts == nil && tools.isEmpty { return nil }
        var m = SystemMessage(content: content.joined(separator: "\n\n"), toolsAdded: tools, timestamp: ts ?? Date(timeIntervalSince1970: 0))
        if !order.isEmpty { m.sections = Dictionary(uniqueKeysWithValues: order.map { ($0, sections[$0] ?? nil) }) }
        return m
    }

    public struct ToolStateChanges: Sendable { public var toolsAdded: [ToolDecl]; public var toolsRemoved: [String] }

    /// A changed definition is a removal followed by an addition.
    public static func toolStateChanges(previous: [ToolDecl], current: [ToolDecl]) -> ToolStateChanges {
        let prev = Dictionary(previous.map { ($0.name, $0) }, uniquingKeysWith: { $1 })
        let cur = Dictionary(current.map { ($0.name, $0) }, uniquingKeysWith: { $1 })
        return ToolStateChanges(
            toolsAdded: current.filter { prev[$0.name] != $0 },
            toolsRemoved: previous.filter { cur[$0.name] != $0 }.map(\.name))
    }
}
