import Foundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI
import UIKit

/// Hi's answer at the top of Home (ia-spec 3.2): the question, the answer while it is written and when done, and *Open*, *Keep*,
/// *Copy*, *Close*. Keep is offered for a conversation answer (an Ask is already a memory). Close hides this answer until another one
/// replaces it. The answer itself comes from the Stage driver, as before.
struct AnswerCard: View {
    let session: NoteSession
    private var compose: HomeCompose { .shared }

    var body: some View {
        let _ = LanguageModel.shared.current
        if case .answer(let a) = session.stage.occupant, let id = a.entryID, compose.closedAnswer != id {
            card(a, id: id)
                .transition(.blurFade(blur: Motion.td.blur2, dy: Motion.td.d4))
        }
    }

    private func isChat(_ id: String) -> Bool { id.hasPrefix(StageMapper.chatPrefix) }

    private func card(_ a: StageAnswer, id: String) -> some View {
        let plain = AnswerMarkup.parse(MarkdownPlain.text(a.text), citationCount: a.citationIDs.count).plain
        let done = a.phase == .done || a.phase == .stopped
        return VStack(alignment: .leading, spacing: 12) {
            HiTextStack(.caption, above: .body) {
                Text(a.question).hiType(.caption, script: .of(a.question)).foregroundStyle(Color.sh.mutedForeground).lineLimit(2)
                Text(plain.isEmpty ? V4.tasks("answer.writing") : plain).hiType(.body, script: .of(plain))
                    .foregroundStyle(plain.isEmpty ? Color.sh.mutedForeground : Color.sh.foreground)
                    .lineLimit(6)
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
        .accessibilityIdentifier("home.answer")
    }

    /// An Ask opens its Peek; a conversation answer its own record.
    private func open(_ id: String) {
        HiHaptics.selection()
        session.stage.open(isChat(id) ? .record(id: id) : .peek(entryID: id))
    }
}
