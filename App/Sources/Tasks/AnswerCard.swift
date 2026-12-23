import Foundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI
import UIKit

/// Hi's answer at the top of Home (ia-spec 3.2): "Hi · {time}", the answer while it is written and when done, and *Open*, *Keep*,
/// *Copy*, *Close*. Keep is offered for a conversation answer (an Ask is already a memory). The answer stays until it is closed or a
/// new answer replaces it: the Stage driver may hand the Stage to an approval or a recording, so the card keeps the last answer it saw
/// (`HomeCompose.lastAnswer`) and shows the live one while the driver still holds it.
struct AnswerCard: View {
    let session: NoteSession
    private var compose: HomeCompose { .shared }

    /// The tallest a structured answer is shown here; *Open* shows all of it.
    static let documentHeight: CGFloat = 280

    var body: some View {
        let _ = LanguageModel.shared.current
        if let a = HomeCompose.answer(in: session.stage) ?? compose.lastAnswer, let id = a.entryID, compose.closedAnswer != id {
            card(a, id: id)
                .transition(.blurFade(blur: Motion.td.blur2, dy: Motion.td.d4))
        }
    }

    private func isChat(_ id: String) -> Bool { id.hasPrefix(StageMapper.chatPrefix) }

    private func card(_ a: StageAnswer, id: String) -> some View {
        let streaming = a.phase == .streaming
        let (_, structured) = AnswerBody.markup(a.text, citationCount: a.citationIDs.count, streaming: streaming)
        let plain = AnswerMarkup.parse(MarkdownPlain.text(a.text), citationCount: a.citationIDs.count).plain
        let done = a.phase == .done || a.phase == .stopped
        let title = V4.tasks("answer.title", PageFormat.time(compose.lastAnswerAt ?? session.now))
        return VStack(alignment: .leading, spacing: 12) {
            HiTextStack(.caption, above: .body) {
                Text(title).hiType(.caption, strong: true, script: .of(title)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
                if plain.isEmpty {
                    Text(V4.tasks("answer.writing")).hiType(.body).foregroundStyle(Color.sh.mutedForeground)
                } else if structured {
                    // Lists, tables and headings: the document renderer, as the Stage used (no raw markup on Home).
                    MarkdownTextBlocks(text: a.text, streaming: streaming, hardBreaks: false, citationCount: a.citationIDs.count)
                        .frame(maxWidth: .infinity, maxHeight: Self.documentHeight, alignment: .topLeading)
                        .clipped()
                        .accessibilityIdentifier("stage.answer.document")
                } else {
                    Text(plain).hiType(.body, script: .of(plain)).foregroundStyle(Color.sh.foreground)
                        .lineLimit(6)
                }
            }
            if done {
                HStack(spacing: 4) {
                    ShButton(V4.tasks("answer.open"), variant: .outline, size: .sm) { open(id) }
                        .accessibilityIdentifier("answer.open")
                    if isChat(id), session.chat.turn(id)?.keptID == nil {
                        ShButton(V4.tasks("answer.keep"), variant: .ghost, size: .sm) { session.keepChat(id) }
                            .accessibilityIdentifier("answer.keep")
                    }
                    ShButton(V4.tasks("answer.copy"), variant: .ghost, size: .sm) {
                        UIPasteboard.general.string = plain
                        HiHaptics.light()
                        session.model.toaster.show(V4.home("toast.copied"))
                    }
                    .accessibilityIdentifier("answer.copy")
                    Spacer(minLength: 0)
                    ShButton(icon: .x, variant: .ghost, size: .iconSm) { compose.closedAnswer = id }
                        .accessibilityLabel(V4.tasks("answer.close"))
                        .accessibilityIdentifier("answer.close")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .shCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.answer")
    }

    /// An Ask opens its Peek; a conversation answer its own record.
    private func open(_ id: String) {
        HiHaptics.selection()
        session.stage.open(isChat(id) ? .record(id: id) : .peek(entryID: id))
    }
}
