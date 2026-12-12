import HiCore
import HiDesign
import SwiftUI

/// What a Peek shows for a note that carries a document (doc ux-v4/34 section 4): the title, its first lines and Open (full screen).
/// A Markdown document can also be read right here (Read here / Hide); a web page only opens full screen.
struct DocumentPeek: View {
    let memoryID: String
    let title: String
    let format: DocumentFormat
    let vault: Vault

    @State private var preview = ""
    @State private var rendered: RenderedMarkdown?
    @State private var origin: MarkdownOrigin = .owner
    @State private var reading = false
    @State private var missing = false
    @State private var opening = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let _ = LanguageModel.shared.current
        let showsTitle = !title.isEmpty && !reading
        let showsText = missing || (reading && rendered != nil) || !preview.isEmpty
        VStack(alignment: .leading, spacing: 12) {
            if showsTitle || showsText {
                // The title (`body` strong) over the preview (`callout`) or the missing line (`caption`): the type scale's stack gap.
                HiTextStack(.body, above: missing ? .caption : .callout) {
                    if showsTitle {      // reading inline: the document's own heading takes the place of the title
                        Text(verbatim: title)
                            .hiType(.body, strong: true, script: .of(title))
                            .foregroundStyle(Color.sh.foreground)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("doc.peek.title")
                    }
                    if missing {
                        HiText(V4.docs("missing"), .caption)
                    } else if reading, let rendered {
                        MarkdownBlocksView(doc: rendered.doc, inline: rendered.inline, bleed: 16)
                            .environment(\.markdownMedia, MarkdownMediaContext(origin: origin, filesRoot: vault.filesDirectory))
                            .transition(.opacity)
                            .accessibilityIdentifier("doc.peek.reader")
                    } else if !preview.isEmpty {
                        Text(verbatim: preview)
                            .hiType(.callout, script: .of(preview))
                            .foregroundStyle(Color.sh.mutedForeground)
                            .lineLimit(5)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("doc.peek.preview")
                    }
                }
            }
            HStack(spacing: 8) {
                ShButton(V4.docs("open"), icon: .bookOpenText, variant: .default, size: .sm, loading: opening) { open() }
                    .disabled(missing)
                    .accessibilityIdentifier("doc.peek.open")
                if format == .markdown, rendered != nil {
                    ShButton(V4.docs(reading ? "read.hide" : "read"), variant: .outline, size: .sm) {
                        withAnimation(reduce ? nil : Motion.td.smoothOut(Motion.td.fast)) { reading.toggle() }
                    }
                    .accessibilityIdentifier("doc.peek.read")
                }
                Spacer(minLength: 0)
                HiText(V4.docs(format == .html ? "kind.html" : "kind.markdown"), .caption)
            }
        }
        .task(id: memoryID) { await load() }
    }

    private func load() async {
        guard let ref = await DocumentRef.load(memoryID: memoryID, vault: vault) else { missing = true; return }
        let f = ref.format
        origin = ref.origin
        preview = await Task.detached(priority: .userInitiated) { DocumentStore.preview(ref.content, format: f) }.value
        if f == .markdown { rendered = await RenderedMarkdown.make(ref.content) }
    }

    private func open() {
        opening = true
        Task {
            let ok = await DocumentViewer.shared.open(memoryID: memoryID, vault: vault)
            opening = false
            if !ok { missing = true }
        }
    }
}
