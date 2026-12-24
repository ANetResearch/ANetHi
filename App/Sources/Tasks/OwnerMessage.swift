import HiCore
import HiDesign
import SwiftUI

/// An owner's message in a task's conversation (ia-spec 4.1 T2): at the right, in a bubble; the agent's replies stay at the left as text.
/// `caption`: what goes above the bubble (the time, the device it came from); `note`: a line under it ("Not confirmed yet", "Cut").
struct OwnerMessage: View {
    let text: String
    var caption: String? = nil
    var note: String? = nil

    var body: some View {
        HiTextStack(.caption, above: .callout, alignment: .trailing) {
            if let caption, !caption.isEmpty {
                Text(caption).hiType(.caption, script: .of(caption)).foregroundStyle(Color.sh.mutedForeground).monospacedDigit()
            }
            Text(text).hiType(.callout, script: .of(text)).foregroundStyle(Color.sh.foreground)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.sh.muted, in: .rect(cornerRadius: ShRadius.lg, style: .continuous))
            if let note, !note.isEmpty {
                Text(note).hiType(.caption, script: .of(note)).foregroundStyle(Color.sh.mutedForeground)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([V4.node("inbox.me"), caption, text, note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// The name of a tool call as the owner reads it: the frozen terms (a Task or Agent call is a *Subtask*, an edit is a *Changed file*)
/// and words for the common tools, in the app's language; any other tool keeps its own name.
enum ToolLabel {
    static func name(_ tool: String) -> String {
        if TaskFold.subtaskTools.contains(tool) { return V4.node("inbox.conv.subagent") }
        if TaskFold.changeTools.contains(tool) { return V4.node("inbox.tool.name.changed") }
        if TaskFold.readTools.contains(tool) { return V4.node("inbox.tool.name.read") }
        if TaskFold.runTools.contains(tool) { return V4.node("inbox.tool.name.ran") }
        switch tool {
        case "WebSearch": return V4.node("inbox.tool.name.web")
        case "WebFetch": return V4.node("inbox.tool.name.fetch")
        case "Grep", "Glob": return V4.node("inbox.tool.name.search")
        default: return tool
        }
    }
}
