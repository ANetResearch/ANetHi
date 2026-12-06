import AppIntents
import HiCore
import HiDesign
import SwiftUI

// App 目标独有的 Intent（Siri / 快捷指令；§10.5）。控件 / Live Activity 用的在 Intents/Shared/。

/// `记一笔`：把一段文字写进便笺流（先落盘后处理）。
struct AddNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a note"
    static let description = IntentDescription("Save a line of text to your ANet Hi note.")
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Text", requestValueDialog: "What do you want to note?") var text: String
    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to Hi") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await HiIntentSupport.saveText(text, entry: .shortcut)
        return .result(dialog: "Saved.")
    }
}

/// `存入 Hi`：文字和 / 或文件（「截屏 → 存入 Hi」个人自动化把截图传进来；补充相册扫描）。
struct SaveToHiIntent: AppIntent {
    static let title: LocalizedStringResource = "Save to ANet Hi"
    static let description = IntentDescription("Save text, images or files to your ANet Hi note.")
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Content") var text: String?
    @Parameter(title: "Files", supportedContentTypes: [.image, .pdf, .plainText, .movie]) var files: [IntentFile]?
    static var parameterSummary: some ParameterSummary { Summary("Save \(\.$text) \(\.$files) to Hi") }

    @MainActor
    func perform() async throws -> some IntentResult {
        let files = files ?? []
        if files.isEmpty {
            if let text, !text.isEmpty { try await HiIntentSupport.saveText(text, entry: .shortcut) }
        } else {
            try HiIntentSupport.saveFiles(files, text: text)
        }
        return .result()
    }
}

/// `问 Hi`：问题 → mono 短答 + `在 Hi 里查看`。走 App 内同一条问答管线（本地检索 + 脱敏，原文不外发）。
/// Round 5: titled "Ask Hi a question" so it does not collide with "Ask Hi" (`ListenIntent`, the Action Button's listening entry).
struct AskHiIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Hi a question"
    static let description = IntentDescription("Ask a question about your memories. Your raw text never leaves this phone unredacted.")
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Question", requestValueDialog: "What do you want to ask Hi?") var question: String
    static var parameterSummary: some ParameterSummary { Summary("Ask Hi \(\.$question)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let raw = await HiRuntime.shared.ask?(question).map { MarkdownPlain.text($0) }     // Siri reads and shows text, never Markdown
        let answer = (raw?.isEmpty == false ? raw : nil) ?? String(localized: "Nothing found in your memories yet.", bundle: .main.hi, locale: .hi, comment: "Siri answer when Ask finds nothing")
        let short = HiIntentSupport.shorten(answer, to: 280)
        return .result(value: short, dialog: IntentDialog(stringLiteral: short), view: AskSnippet(answer: short, question: question))
    }
}

struct AskSnippet: View {
    let answer: String
    let question: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(answer).font(.shMono(.sm)).foregroundStyle(Color.sh.foreground).lineLimit(8)
            Button(intent: OpenHiAskIntent(question: question)) {
                Text(verbatim: nL("Open in Hi")).font(.sh(.sm, .medium))
            }
            .buttonStyle(.sh(.outline, size: .sm))
        }
        .padding(16)
    }
}

struct OpenHiAskIntent: AppIntent {
    static let title: LocalizedStringResource = "Open in Hi"
    static var supportedModes: IntentModes { .foreground(.immediate) }
    @Parameter(title: "Question") var question: String
    init() {}
    init(question: String) { self.question = question }
    @MainActor func perform() async throws -> some IntentResult {
        HiRuntime.shared.pendingRoute = "ask:" + question
        return .result()
    }
}

/// 截屏入库：按水位线从相册「截屏」相簿取新图（design v1 §4 #2）。
struct IngestScreenshotsIntent: AppIntent {
    static let title: LocalizedStringResource = "Save new screenshots to Hi"
    static let description = IntentDescription("Save your new screenshots as ANet Hi memories.")
    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        let n = try await HiRuntime.shared.ingestScreenshots?() ?? 0
        return .result(value: n)
    }
}

struct HiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddNoteIntent(),
                    phrases: ["Add a note to \(.applicationName)", "\(.applicationName) quick note"],
                    shortTitle: "Add a note", systemImageName: "square.and.pencil")
        AppShortcut(intent: StartVoiceCaptureIntent(),
                    phrases: ["Record with \(.applicationName)", "\(.applicationName) record"],
                    shortTitle: "Record with Hi", systemImageName: "waveform")
        // "Ask Hi / 问 Hi" first: the listening entry (Action Button, Back Tap through Shortcuts, Siri). Round 5.
        AppShortcut(intent: ListenIntent(),
                    phrases: ["Ask \(.applicationName)", "Note with \(.applicationName)"],
                    shortTitle: "Ask Hi", systemImageName: "mic")
        AppShortcut(intent: AskHiIntent(),
                    phrases: ["Ask \(.applicationName) a question"],
                    shortTitle: "Ask a question", systemImageName: "bubble.left")
        AppShortcut(intent: SaveToHiIntent(),
                    phrases: ["Save to \(.applicationName)"],
                    shortTitle: "Save to Hi", systemImageName: "tray.and.arrow.down")
        AppShortcut(intent: IngestScreenshotsIntent(),
                    phrases: ["\(.applicationName) save screenshots"],
                    shortTitle: "Save screenshots", systemImageName: "camera.viewfinder")
    }
}

enum HiIntentSupport {
    @MainActor
    static func saveText(_ text: String, entry: MemoryItem.Entry) async throws {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if let submit = HiRuntime.shared.submitText { await submit(t); return }
        try HiPaths.spool.write(.init(kind: .text, entry: entry, userText: t))
    }

    @MainActor
    static func saveFiles(_ files: [IntentFile], text: String?) throws {
        var kind: MemoryItem.Kind = .file
        let entry = Spool.Entry(kind: .file, entry: .shortcut, userText: (text?.isEmpty ?? true) ? nil : text)
        var e = entry
        if files.contains(where: { $0.type?.conforms(to: .image) == true }) { kind = .photo }
        e.kind = kind
        try HiPaths.spool.write(e) { dir in
            var out: [Spool.Entry.File] = []
            for (i, f) in files.enumerated() {
                let name = f.filename.isEmpty ? "shortcut-\(i)" : f.filename
                try f.data.write(to: dir.appendingPathComponent(name))
                out.append(.init(name: name, mime: f.type?.preferredMIMEType ?? "application/octet-stream"))
            }
            return out
        }
        HiRuntime.shared.drainSpool?()
    }

    static func shorten(_ s: String, to n: Int) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count <= n ? t : String(t.prefix(n)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
