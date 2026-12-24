import Foundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI

/// What the Stage reported that Home keeps once it is a list (ia-spec 3.2 removes the Stage, not what it said), above the composer:
/// - Hi's notices: the photo question (a photo without words waits for them, `awaitsWords`), the microphone or the camera turned
///   off, a draft to send or edit, an answer that could not be written;
/// - the live words while recording;
/// - the greeting while Home lists nothing;
/// - the trace of the last send ("Kept", "Reminder at 15:00"), with *Undo* for 5 s after a voice note kept by mistake.
///
/// Approvals, answers and runs are not here: they are request cards, the answer card and task rows. The 5-second *Change* is gone
/// with the mode words (3.2).
struct HomeStageStrip: View {
    let session: NoteSession
    let driver: StageDriver
    /// Home lists nothing yet: the greeting may show.
    let emptyHome: Bool
    @Environment(\.dynamicTypeSize) private var dts

    private var stage: StageState { session.stage }

    /// The trace steps back while recording or while the owner writes (one thing at a time, as on the Stage).
    private var traceHidden: Bool { stage.occupant.isRecording || !session.trimmedDraft.isEmpty }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 8) {
            occupant
            traceRow
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, HomeMetrics.contentInset)
        .motion(Motion.td.easeInOut(Motion.td.quick), value: stage.occupant.identityKey)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.strip")
    }

    // MARK: Notices, recording, greeting

    @ViewBuilder private var occupant: some View {
        switch stage.occupant {
        case .notice(let n) where n.kind == .question:
            QuestionStage(driver: driver, notice: n)
                .transition(.opacity)
        case .notice(let n):
            NoticeStage(session: session, driver: driver, notice: n)
                .transition(.opacity)
        case .recording(let r):
            RecordingStage(session: session, recording: r, size: .body)
                .transition(.opacity)
        case .greeting(let g) where emptyHome:
            GreetingStage(sentence: g, showsIntentLine: !session.hasSentBefore)
                .opacity(session.isComposerFocused ? 0 : 1)
                .padding(.bottom, 12)      // clear of the composer's top edge
                .transition(.opacity)
        default:
            EmptyView()
        }
    }

    // MARK: The trace of the last send

    /// What the last send did, said as a sentence (intent spec 8.4); the Stage's own trace otherwise.
    private var outcomeTrace: TraceItem? { session.router.traceOutcome.flatMap(IntentCopy.trace(for:)) }

    @ViewBuilder private var traceRow: some View {
        if let t = outcomeTrace ?? stage.trace, !traceHidden {
            let text = V4.render(t.text)
            let glyph: LucideIcon? = stage.keptPulse == t.id ? .check : (t.glyph == .ask ? nil : TraceGlyphIcon.icon(t.glyph))
            // Not a list row (3.2 lists no other element): a hairline separates it from the list, and it reads in caption type.
            VStack(alignment: .leading, spacing: 4) {
                ShSeparator()
                HStack(spacing: 8) {
                    ShButton(variant: .ghost, size: .sm, action: { open(t) }) {
                        HStack(spacing: 8) {
                            if let glyph { MorphIcon(glyph, size: 16).foregroundStyle(Color.sh.mutedForeground).accessibilityHidden(true) }
                            Text(text).hiType(.caption, script: .of(text)).foregroundStyle(Color.sh.mutedForeground)
                                .lineLimit(dts >= .accessibility1 ? 2 : 1).truncationMode(.tail).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, -12)
                    .accessibilityLabel(V4.home("trace.a11y", text))
                    .accessibilityIdentifier("home.trace")
                    if let u = session.voiceUndo, u.id == t.entryID {      // a voice note kept by a release: Undo for 5 s, in place
                        ShButton(V4.home("toast.undo"), variant: .outline, size: .sm) { HiHaptics.selection(); session.undoVoice() }
                            .accessibilityIdentifier("home.trace.undo")
                            .transition(.opacity)
                    }
                }
            }
            .motion(Motion.td.easeInOut(Motion.td.quick), value: session.voiceUndo)
            .id(t.id)
            .transition(.blurFade(blur: Motion.td.blur2, dy: Motion.td.d4))
        }
    }

    private func open(_ t: TraceItem) {
        HiHaptics.selection()
        if t.mergedIDs.count > 1 { stage.open(.peekList(ids: t.mergedIDs)) }
        else if let id = t.entryID { stage.open(.peek(entryID: id)) }
    }
}
